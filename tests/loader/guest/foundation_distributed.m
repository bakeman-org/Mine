/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <Foundation/Foundation.h>
#include <stdlib.h>
#include <string.h>
@interface Recorder : NSObject
@property(retain) NSMutableArray *values;
@end
@implementation Recorder
- (instancetype)init {
    if ((self = [super init]))
        _values = [NSMutableArray array];
    return self;
}
- (void)note:(NSNotification *)n {
    CHECK(NSThread.isMainThread && [n.object isEqual:@"shared"]);
    [_values addObject:n.userInfo[@"sequence"]];
}
@end
static void sendFromPeer(NSString *mode) {
    NSTask *worker = [NSTask new];
    worker.executableURL = NSBundle.mainBundle.executableURL;
    worker.arguments = @[ mode ];
    NSMutableDictionary *environment = [NSProcessInfo.processInfo.environment mutableCopy];
    if ([mode isEqual:@"other"])
        environment[@"XDG_SESSION_ID"] = @"second";
    worker.environment = environment;
    NSError *error = nil;
    CHECK([worker launchAndReturnError:&error] && !error);
    [worker waitUntilExit];
    CHECK(worker.terminationStatus == 0);
}
static void pumpUntil(BOOL (^done)(void)) {
    NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:2];
    while (!done() && limit.timeIntervalSinceNow > 0) {
        [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:limit];
    }
    CHECK(done());
}
int main(int argc, char **argv) {
    @try {
        @autoreleasepool {
            if (argc > 1) {
                NSDistributedNotificationCenter *c = NSDistributedNotificationCenter.defaultCenter;
                CHECK(c);
                if (!strcmp(argv[1], "other")) {
                    [c postNotificationName:@"foreign"
                                     object:@"shared"
                                   userInfo:@{
                                       @"sequence" : @0
                                   }];
                    [c postNotificationName:@"foreign"
                                     object:@"shared"
                                   userInfo:@{
                                       @"sequence" : @2
                                   }
                                    options:NSDistributedNotificationPostToAllSessions];
                } else {
                    for (int i = 1; i <= 3; i++)
                        [c postNotificationName:@"messages"
                                         object:@"shared"
                                       userInfo:@{
                                           @"sequence" : @(i)
                                       }];
                    [c postNotificationName:@"flush" object:@"shared" userInfo:@{@"sequence" : @1}];
                }
                return 0;
            }
            char tmp[] = "/tmp/mine-distributed-XXXXXX";
            CHECK(mkdtemp(tmp) && !setenv("XDG_RUNTIME_DIR", tmp, 1) &&
                  !setenv("XDG_SESSION_ID", "first", 1));
            NSDistributedNotificationCenter *c = NSDistributedNotificationCenter.defaultCenter;
            CHECK(c && c == [NSDistributedNotificationCenter
                                notificationCenterForType:NSLocalNotificationCenterType]);
            NSString *key = [[NSString alloc] initWithUTF8String:"shared"];
            Recorder *coalesce = [Recorder new], *hold = [Recorder new], *drop = [Recorder new];
            [c addObserver:coalesce selector:@selector(note:) name:@"messages" object:key];
            [c addObserver:hold
                          selector:@selector(note:)
                              name:@"messages"
                            object:key
                suspensionBehavior:NSNotificationSuspensionBehaviorHold];
            [c addObserver:drop
                          selector:@selector(note:)
                              name:@"messages"
                            object:key
                suspensionBehavior:NSNotificationSuspensionBehaviorDrop];
            Recorder *flush = [Recorder new];
            [c addObserver:flush
                          selector:@selector(note:)
                              name:@"flush"
                            object:key
                suspensionBehavior:NSNotificationSuspensionBehaviorDeliverImmediately];
            __block int markers = 0, others = 0;
            id marker = [c addObserverForName:@"flush"
                                       object:key
                                        queue:nil
                                   usingBlock:^(NSNotification *n) {
                                     markers++;
                                   }];
            id foreign = [c addObserverForName:@"foreign"
                                        object:key
                                         queue:nil
                                    usingBlock:^(NSNotification *n) {
                                      CHECK([n.userInfo[@"sequence"] intValue] == 2);
                                      others++;
                                    }];
            c.suspended = YES;
            sendFromPeer(@"first");
            pumpUntil(^BOOL {
              return markers == 1;
            });
            CHECK(([coalesce.values isEqual:@[ @3 ]] && [hold.values isEqual:@[ @1, @2, @3 ]] &&
                   !drop.values.count && c.suspended));
            c.suspended = NO;
            sendFromPeer(@"other");
            pumpUntil(^BOOL {
              return others == 1;
            });
            [c removeObserver:coalesce name:@"messages" object:@"shared"];
            [c postNotificationName:@"messages"
                             object:key
                           userInfo:@{
                               @"sequence" : @4
                           }
                 deliverImmediately:YES];
            pumpUntil(^BOOL {
              return drop.values.count == 1;
            });
            CHECK(coalesce.values.count == 1 && [hold.values.lastObject intValue] == 4);
            BOOL rejected = NO;
            @try {
                [c postNotificationName:@"bad" object:key userInfo:@{@"value" : [NSObject new]}];
            } @catch (NSException *e) {
                rejected = [e.name isEqual:NSInvalidArgumentException];
            }
            CHECK(rejected);
            [c removeObserver:marker];
            [c removeObserver:foreign];
            [c removeObserver:flush];
            [c removeObserver:hold];
            [c removeObserver:drop];
            CHECK([NSFileManager.defaultManager removeItemAtPath:[NSString stringWithUTF8String:tmp]
                                                           error:NULL]);
        }
    } @catch (NSException *e) {
        fprintf(stderr, "%s: %s\n", e.name.UTF8String, e.reason.UTF8String);
        return 1;
    }
    puts("foundation-distributed:peer process session filters queue suspension coalescing flush");
    return 0;
}
