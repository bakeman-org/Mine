/* SPDX-License-Identifier: MIT */
#import <Foundation/Foundation.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

@protocol NamedEcho
- (void)echo:(NSString *)message reply:(void (^)(NSString *))reply;
@end

@interface NamedListener : NSObject <NSXPCListenerDelegate, NamedEcho> {
    NSMutableArray *_connections;
}
@end

@implementation NamedListener
- (instancetype)init {
    if ((self = [super init])) _connections = [NSMutableArray new];
    return self;
}
- (BOOL)listener:(NSXPCListener *)listener shouldAcceptNewConnection:(NSXPCConnection *)connection {
    (void)listener;
    if (connection.processIdentifier <= 0 || connection.effectiveUserIdentifier != geteuid())
        return NO;
    connection.exportedInterface = [NSXPCInterface interfaceWithProtocol:@protocol(NamedEcho)];
    connection.exportedObject = self;
    [_connections addObject:connection];
    [connection resume];
    return YES;
}
- (void)echo:(NSString *)message reply:(void (^)(NSString *))reply {
    reply([message stringByAppendingString:@" from service"]);
}
- (void)dealloc {
    [_connections release];
    [super dealloc];
}
@end

static int invalidated(NSString *name, NSXPCConnectionOptions options) {
    NSXPCConnection *connection = [[NSXPCConnection alloc] initWithMachServiceName:name options:options];
    if (!connection) return 10;
    __block int invalid = 0;
    connection.invalidationHandler = ^{ __atomic_store_n(&invalid, 1, __ATOMIC_RELEASE); };
    [connection resume];
    for (int attempt = 0; attempt < 400; attempt++) {
        if (__atomic_load_n(&invalid, __ATOMIC_ACQUIRE)) {
            [connection release];
            return 0;
        }
        usleep(10000);
    }
    [connection invalidate];
    [connection release];
    return 11;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc < 3) return 1;
        NSString *name = [NSString stringWithUTF8String:argv[2]];
        const char *mode = argv[1];
        if (strcmp(mode, "server") == 0 || strcmp(mode, "duplicate") == 0) {
            NSXPCListener *listener = [[NSXPCListener alloc] initWithMachServiceName:name];
            if (strcmp(mode, "duplicate") == 0) {
                [listener release];
                return listener ? 2 : 0;
            }
            if (!listener || !listener.endpoint) return 3;
            NamedListener *delegate = [NamedListener new];
            listener.delegate = delegate;
            [listener resume];
            printf("READY %d\n", getpid());
            fflush(stdout);
            (void)getchar();
            [listener invalidate];
            [listener release];
            [delegate release];
            return 0;
        }
        if (strcmp(mode, "absent") == 0) return invalidated(name, 0);
        if (strcmp(mode, "privileged") == 0) return invalidated(name, NSXPCConnectionPrivileged);
        if (strcmp(mode, "client") != 0 || argc != 4) return 4;

        NSXPCConnection *connection = [[NSXPCConnection alloc] initWithMachServiceName:name options:0];
        if (![connection.serviceName isEqualToString:name]) return 5;
        connection.remoteObjectInterface = [NSXPCInterface interfaceWithProtocol:@protocol(NamedEcho)];
        [connection resume];
        __block NSString *reply = nil;
        id<NamedEcho> service = [connection synchronousRemoteObjectProxyWithErrorHandler:^(NSError *error) {
            fprintf(stderr, "Named XPC failed: %ld\n", (long)error.code);
        }];
        [service echo:@"request" reply:^(NSString *value) { reply = [value copy]; }];
        BOOL good = [reply isEqualToString:@"request from service"] &&
                    connection.processIdentifier == atoi(argv[3]) &&
                    connection.effectiveUserIdentifier == geteuid();
        [reply release];
        [connection invalidate];
        [connection release];
        return good ? 0 : 6;
    }
}
