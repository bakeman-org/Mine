/* SPDX-License-Identifier: MIT */
#import <Foundation/Foundation.h>
#import <Foundation/NSPort.h>

@interface NSPortMessage : NSObject
@end

@implementation NSPortMessage {
    NSPort *_sendPort, *_receivePort;
    NSMutableArray *_components;
}
- (instancetype)initWithSendPort:(NSPort *)sendPort receivePort:(NSPort *)receivePort
                      components:(NSArray *)components {
    if ((self = [super init])) {
        _sendPort = [sendPort retain];
        _receivePort = [receivePort retain];
        _components = [components ?: @[] mutableCopy];
    }
    return self;
}
- (void)dealloc {
    [_sendPort release];
    [_receivePort release];
    [_components release];
    [super dealloc];
}
- (NSPort *)sendPort { return _sendPort; }
- (NSPort *)receivePort { return _receivePort; }
- (NSArray *)components { return _components; }
- (BOOL)sendBeforeDate:(NSDate *)date {
    // Guest-side mach messaging has no host transport; callers fall back to
    // distributed notifications or XPC when this fails.
    (void)date;
    return NO;
}
@end

@interface NSPortNameServer : NSObject
+ (NSPortNameServer *)systemPortNameServer;
@end
@implementation NSPortNameServer
+ (NSPortNameServer *)systemPortNameServer {
    static NSPortNameServer *server;
    if (!server) server = [self new];
    return server;
}
- (BOOL)registerPort:(NSPort *)port name:(NSString *)name { (void)port; (void)name; return NO; }
- (void)removePortForName:(NSString *)name { (void)name; }
- (NSPort *)portForName:(NSString *)name host:(NSString *)host { (void)name; (void)host; return nil; }
@end

@interface NSMachBootstrapServer : NSPortNameServer
+ (instancetype)sharedInstance;
@end
@implementation NSMachBootstrapServer
+ (instancetype)sharedInstance {
    static NSMachBootstrapServer *server;
    if (!server) server = [self new];
    return server;
}
- (NSPort *)portForName:(NSString *)name { return [self portForName:name host:nil]; }
- (NSPort *)portForName:(NSString *)name host:(NSString *)host { (void)name; (void)host; return nil; }
- (BOOL)registerPort:(NSPort *)port name:(NSString *)name { (void)port; (void)name; return NO; }
@end
