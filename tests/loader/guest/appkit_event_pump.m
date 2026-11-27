/* SPDX-License-Identifier: MIT -- release callback temporaries while awaiting input. */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
#import <CoreFoundation/CFRunLoop.h>

static NSUInteger created, destroyed, eventsDestroyed, turns;

@interface PumpToken : NSObject
@end
@implementation PumpToken
- (instancetype)init {
    if ((self = [super init]))
        ++created;
    return self;
}
- (void)dealloc {
    ++destroyed;
    [super dealloc];
}
@end

@interface PumpEvent : NSEvent
@end
@implementation PumpEvent
- (void)dealloc {
    ++eventsDestroyed;
    [super dealloc];
}
@end

static void postMarker(NSInteger marker) {
    [NSApp postEvent:[PumpEvent otherEventWithType:NSEventTypeApplicationDefined
                                         location:NSZeroPoint
                                    modifierFlags:0
                                        timestamp:marker
                                     windowNumber:0
                                          context:nil
                                          subtype:17
                                            data1:marker
                                            data2:marker + 1]
              atStart:NO];
}

static void scheduleTurn(NSUInteger remaining) {
    [NSRunLoop.mainRunLoop performBlock:^{
      CHECK(NSThread.isMainThread);
      // The preceding callback's temporary must disappear before another
      // callback, even though nextEvent has not returned an input event yet.
      CHECK(created == destroyed);
      if (!remaining) {
          postMarker(101);
          return;
      }
      [[[PumpToken alloc] init] autorelease];
      ++turns;
      CHECK(created == destroyed + 1);
      scheduleTurn(remaining - 1);
    }];
}

static void checkEvent(NSEvent *event, NSInteger marker) {
    CHECK(event && [event isKindOfClass:PumpEvent.class]);
    CHECK(event.type == NSEventTypeApplicationDefined && event.subtype == 17);
    CHECK(event.data1 == marker && event.data2 == marker + 1);
    CHECK(created == destroyed);
}

static void invokeSourceBlock(void *info) {
    ((void (^)(void))info)();
}

static void checkInputWakeBeforeOtherWork(NSApplication *app) {
    NSRunLoop *loop = NSRunLoop.mainRunLoop;
    for (unsigned phase = 0; phase < 3; ++phase) {
        __block unsigned handled = 0;
        void (^later)(void) = ^{ ++handled; };
        void (^sourceAction)(void) = ^{
            if (phase == 1) {
                postMarker(303);
                [loop performInModes:@[NSDefaultRunLoopMode] block:later];
            } else later();
        };
        CFRunLoopSourceContext ctx = {.info = (void *)sourceAction, .perform = invokeSourceBlock};
        CFRunLoopSourceRef source = CFRunLoopSourceCreate(NULL, 0, &ctx);
        CFRunLoopAddSource(CFRunLoopGetCurrent(), source, kCFRunLoopDefaultMode);
        if (phase != 1)
            [loop performInModes:@[NSDefaultRunLoopMode] block:^{ postMarker(303); }];
        if (phase == 2)
            [loop performInModes:@[NSDefaultRunLoopMode] block:later];
        else
            CFRunLoopSourceSignal(source);

        NSEvent *event = [app nextEventMatchingMask:NSEventMaskAny
                                          untilDate:[NSDate dateWithTimeIntervalSinceNow:1]
                                             inMode:NSDefaultRunLoopMode dequeue:YES];
        CHECK(event.data1 == 303 && handled == 0);
        NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:1];
        while (!handled && limit.timeIntervalSinceNow > 0)
            [loop runMode:NSDefaultRunLoopMode beforeDate:limit];
        CHECK(handled == 1);
        CFRunLoopSourceInvalidate(source);
        CFRelease(source);
    }
}

int main(void) {
    @autoreleasepool {
        NSApplication *app = NSApplication.sharedApplication;
        CHECK(app == NSApp && !app.running);
        // No windows or display connection: the only event is posted by the
        // final callback. Keep the caller's pool alive throughout nextEvent.
        @autoreleasepool {
            scheduleTurn(32);
            NSEvent *event = [app nextEventMatchingMask:NSEventMaskAny
                                            untilDate:[NSDate dateWithTimeIntervalSinceNow:2]
                                               inMode:NSDefaultRunLoopMode
                                              dequeue:YES];
            checkEvent(event, 101);
            CHECK(turns == 32 && created == 32 && !eventsDestroyed);
            // An inner per-turn pool must not drain the dequeued return value.
            NSEvent *copy = [event copy];
            checkEvent(copy, 101);
            [copy release];
            CHECK(!eventsDestroyed && event.data1 == 101);
        }
        CHECK(eventsDestroyed == 1);

        @autoreleasepool {
            NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,100,100)
                styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:YES];
            __block NSUInteger fires = 0;
            NSTimer *timer = [NSTimer timerWithTimeInterval:.002
                                                  repeats:YES
                                                    block:^(NSTimer *timer) {
                                                      CHECK(created == destroyed);
                                                      [[[PumpToken alloc] init] autorelease];
                                                      if (++fires == 8) {
                                                          [timer invalidate];
                                                          postMarker(202);
                                                      }
                                                    }];
            // Window tracking uses the shared application queue and runs its
            // timer in tracking mode even though the returned event has no window.
            [NSRunLoop.mainRunLoop addTimer:timer forMode:NSEventTrackingRunLoopMode];
            NSEvent *event = [window nextEventMatchingMask:NSEventMaskAny];
            checkEvent(event, 202);
            CHECK(fires == 8 && !timer.isValid && created == 40 && eventsDestroyed == 1);
            [window release];
        }
        CHECK(eventsDestroyed == 2 && created == 40 && destroyed == 40);
        CHECK(![app nextEventMatchingMask:NSEventMaskAny
                               untilDate:nil
                                  inMode:NSDefaultRunLoopMode
                                 dequeue:YES]);
        checkInputWakeBeforeOtherWork(app);
    }
    puts("appkit-event-pump:blocks timers autorelease returned-event shared-window-tracking");
    return 0;
}
