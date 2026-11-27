/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <Foundation/Foundation.h>
#include <pthread.h>

@interface Tick : NSObject
@property int calls;
@property BOOL main;
- (void)increment:(id)sender;
@end
@implementation Tick
- (void)increment:(id)sender {
    self.calls++;
    self.main = NSThread.isMainThread;
}
@end

static int stage;
static Tick *receiver;
static void *sender(void *unused) {
    @autoreleasepool {
        CHECK(NSRunLoop.currentRunLoop != NSRunLoop.mainRunLoop);
        [NSThread sleepForTimeInterval:.015];
        [receiver performSelectorOnMainThread:@selector(increment:)
                                   withObject:nil
                                waitUntilDone:YES
                                        modes:@[ @"delivery" ]];
        __atomic_store_n(&stage, 1, __ATOMIC_RELEASE);
        [NSRunLoop.mainRunLoop performInModes:@[ @"delivery" ]
                                        block:^{
                                          __atomic_store_n(&stage, 2, __ATOMIC_RELEASE);
                                        }];
    }
    return NULL;
}
int main(void) {
    @autoreleasepool {
        CHECK([NSNumber numberWithBool:YES] == [NSNumber numberWithBool:YES] && [@YES isEqual:@1]);
        CHECK([@(18446744073709551615ULL) compare:@(18446744073709551614ULL)] ==
              NSOrderedDescending);
        CHECK(![@(9007199254740993LL) isEqual:@(9007199254740992.0)] && [@(-1) intValue] == -1);
        CHECK([@(0x8000000000000001ULL).stringValue isEqual:@"9223372036854775809"]);
        CHECK(NSNull.null == [NSNull new] &&
              [@{@"null" : NSNull.null} objectForKey:@"null"] == NSNull.null);
        NSDate *epoch = [NSDate dateWithTimeIntervalSince1970:978307200.125];
        CHECK(epoch.timeIntervalSinceReferenceDate == .125 &&
              [[epoch dateByAddingTimeInterval:-4] timeIntervalSinceDate:epoch] == -4);
        NSRunLoop *loop = NSRunLoop.currentRunLoop;
        CHECK(loop == NSRunLoop.mainRunLoop && loop.currentMode == nil &&
              ![loop runMode:@"empty" beforeDate:NSDate.distantFuture]);
        __block int calls = 0;
        NSTimer *repeater =
            [NSTimer timerWithTimeInterval:.002
                                   repeats:YES
                                     block:^(NSTimer *t) {
                                       CHECK([loop.currentMode isEqual:@"timer"] && t.isValid);
                                       if (++calls == 2)
                                           [t invalidate];
                                     }];
        [loop addTimer:repeater forMode:@"timer"];
        [loop addTimer:repeater forMode:@"timer"];
        [loop runMode:@"other" beforeDate:NSDate.distantFuture];
        CHECK(calls == 0);
        NSDate *timeout = [NSDate dateWithTimeIntervalSinceNow:.5];
        while (calls < 2 && timeout.timeIntervalSinceNow > 0)
            [loop runMode:@"timer" beforeDate:timeout];
        CHECK(calls == 2 && !repeater.isValid && loop.currentMode == nil);
        receiver = [Tick new];
        [receiver performSelector:@selector(increment:) withObject:nil afterDelay:0];
        [NSObject cancelPreviousPerformRequestsWithTarget:receiver
                                                 selector:@selector(increment:)
                                                   object:nil];
        [loop runMode:NSDefaultRunLoopMode beforeDate:NSDate.date];
        CHECK(receiver.calls == 0);
        NSTimer *hold = [NSTimer timerWithTimeInterval:3
                                               repeats:NO
                                                 block:^(NSTimer *t) {
                                                   abort();
                                                 }];
        [loop addTimer:hold forMode:@"delivery"];
        pthread_t thread;
        CHECK(!pthread_create(&thread, NULL, sender, NULL));
        timeout = [NSDate dateWithTimeIntervalSinceNow:1];
        while (__atomic_load_n(&stage, __ATOMIC_ACQUIRE) != 2 && timeout.timeIntervalSinceNow > 0)
            [loop runMode:@"delivery" beforeDate:timeout];
        CHECK(stage == 2 && !pthread_join(thread, NULL) && receiver.calls == 1 && receiver.main);
        [hold invalidate];
        __block BOOL restored = NO;
        [loop performBlock:^{
          [loop performInModes:@[ @"nested" ]
                         block:^{
                           CHECK([loop.currentMode isEqual:@"nested"]);
                         }];
          [loop runMode:@"nested" beforeDate:NSDate.date];
          restored = [loop.currentMode isEqual:NSDefaultRunLoopMode];
        }];
        [loop runMode:NSDefaultRunLoopMode beforeDate:NSDate.date];
        CHECK(restored);
    }
    puts("foundation-runloop:number-precision date modes timers delayed-cancel cross-thread-wake");
    return 0;
}
