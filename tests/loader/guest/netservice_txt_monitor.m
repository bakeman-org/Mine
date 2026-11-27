/* SPDX-License-Identifier: MIT */
#import <Foundation/Foundation.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

static NSString *const monitorMode = @"MineTXTMonitorMode";
static NSString *const serviceType = @"_minemon._tcp.";

#define CHECK(condition) do { \
    if (!(condition)) { \
        fprintf(stderr, "TXT monitor line %d: %s\n", __LINE__, #condition); \
        exit(1); \
    } \
} while (0)

static void announce(const char *message) {
    puts(message);
    fflush(stdout);
}

static NSData *stateBytes(unsigned char version) {
    unsigned char value[] = {'a', 0, version, 0xff};
    return [NSData dataWithBytes:value length:sizeof(value)];
}

static NSData *record(unsigned char version) {
    return [NSNetService dataFromTXTRecordDictionary:@{@"state":stateBytes(version)}];
}

static void waitFor(BOOL (^condition)(void), NSTimeInterval timeout) {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:timeout];
    while (!condition() && deadline.timeIntervalSinceNow > 0) {
        @autoreleasepool {
            if (![NSRunLoop.currentRunLoop runMode:monitorMode
                                       beforeDate:[NSDate dateWithTimeIntervalSinceNow:.03]])
                usleep(5000);
        }
    }
}

@interface TXTObserver : NSObject <NSNetServiceDelegate> {
@public
    NSUInteger updates, resolves, stops;
    BOOL published, stopOnUpdate;
    unsigned char expected;
}
@end
@implementation TXTObserver
- (void)netServiceDidPublish:(NSNetService *)service {
    CHECK(NSThread.isMainThread && !published);
    published = YES;
}
- (void)netServiceDidResolveAddress:(NSNetService *)service {
    CHECK(NSThread.isMainThread && service.port == 18342 && service.addresses.count && service.hostName.length);
    ++resolves;
}
- (void)netServiceDidStop:(NSNetService *)service {
    CHECK(NSThread.isMainThread);
    ++stops;
}
- (void)netService:(NSNetService *)service didNotPublish:(NSDictionary *)error {
    fprintf(stderr, "Publication error: %ld\n", (long)[error[NSNetServicesErrorCode] integerValue]);
    exit(1);
}
- (void)netService:(NSNetService *)service didNotResolve:(NSDictionary *)error {
    fprintf(stderr, "Resolve error: %ld\n", (long)[error[NSNetServicesErrorCode] integerValue]);
    exit(1);
}
- (void)netService:(NSNetService *)service didUpdateTXTRecordData:(NSData *)data {
    CHECK(NSThread.isMainThread && [NSRunLoop.currentRunLoop.currentMode isEqual:monitorMode]);
    CHECK([data isEqual:service.TXTRecordData]);
    CHECK([[NSNetService dictionaryFromTXTRecordData:data][@"state"] isEqual:stateBytes(expected)]);
    ++updates;
    if (stopOnUpdate) [service stopMonitoring];
}
@end

static int publish(NSString *name, TXTObserver *observer) {
    NSNetService *service = [[[NSNetService alloc] initWithDomain:@"" type:serviceType
        name:name port:18342] autorelease];
    CHECK(service);
    service.delegate = observer;
    [service removeFromRunLoop:NSRunLoop.currentRunLoop forMode:NSDefaultRunLoopMode];
    [service scheduleInRunLoop:NSRunLoop.currentRunLoop forMode:monitorMode];
    CHECK([service setTXTRecordData:record(1)]);
    [service publishWithOptions:NSNetServiceNoAutoRename];
    waitFor(^BOOL { return observer->published; }, 8);
    CHECK(observer->published);
    announce("PUBLISHED");
    CHECK(getchar() == 'u' && [service setTXTRecordData:record(2)]);
    announce("UPDATE_SENT");
    CHECK(getchar() == 's' && [service setTXTRecordData:record(3)]);
    announce("PAUSED_UPDATE_SENT");
    CHECK(getchar() == 'q');
    [service stop];
    return 0;
}

static int monitor(NSString *name, TXTObserver *observer) {
    NSNetService *service = [[[NSNetService alloc] initWithDomain:@"local." type:serviceType
        name:name] autorelease];
    CHECK(service);
    service.delegate = observer;
    [service removeFromRunLoop:NSRunLoop.currentRunLoop forMode:NSDefaultRunLoopMode];
    CHECK(!service.TXTRecordData);
    observer->expected = 1;
    [service startMonitoring];
    [service startMonitoring];
    [service scheduleInRunLoop:NSRunLoop.currentRunLoop forMode:monitorMode];
    [service scheduleInRunLoop:NSRunLoop.currentRunLoop forMode:monitorMode];
    announce("MONITORING");
    waitFor(^BOOL { return observer->updates == 1; }, 8);
    CHECK(observer->updates == 1 && observer->resolves == 0);

    // Resolving the same receiver must not replace its monitor.
    [service resolveWithTimeout:8];
    waitFor(^BOOL { return observer->resolves != 0; }, 8);
    CHECK(observer->resolves);
    [service stop];
    waitFor(^BOOL { return observer->stops != 0; }, 2);
    CHECK(observer->stops == 1);
    observer->expected = 2;
    observer->stopOnUpdate = YES;
    announce("INITIAL_AND_RESOLVED");
    waitFor(^BOOL { return observer->updates == 2; }, 8);
    CHECK(observer->updates == 2);
    [service stopMonitoring];
    announce("UPDATED_AND_STOPPED");

    CHECK(getchar() == 'r');
    waitFor(^BOOL { return observer->updates != 2 || observer->stops != 1; }, .4);
    CHECK(observer->updates == 2 && observer->stops == 1);
    CHECK([[NSNetService dictionaryFromTXTRecordData:service.TXTRecordData][@"state"] isEqual:stateBytes(2)]);
    observer->expected = 3;
    observer->stopOnUpdate = NO;
    [service startMonitoring];
    waitFor(^BOOL { return observer->updates == 3; }, 8);
    CHECK(observer->updates == 3 && observer->stops == 1);
    [service stopMonitoring];
    announce("RESTARTED");
    return 0;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        CHECK(argc == 3);
        TXTObserver *observer = [[[TXTObserver alloc] init] autorelease];
        NSString *mode = [NSString stringWithUTF8String:argv[1]];
        NSString *name = [NSString stringWithUTF8String:argv[2]];
        if ([mode isEqual:@"publish"]) return publish(name, observer);
        CHECK([mode isEqual:@"monitor"]);
        return monitor(name, observer);
    }
}
