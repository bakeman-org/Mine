/* SPDX-License-Identifier: MIT -- standalone event order, real bitmap paint and fairness probe. */
#import <AppKit/AppKit.h>
#include <dispatch/dispatch.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#define CHECK(x)                                                                                   \
    do {                                                                                           \
        if (!(x)) {                                                                                \
            fprintf(stderr, "event-batch:%d:%s\n", __LINE__, #x);                                  \
            abort();                                                                               \
        }                                                                                          \
    } while (0)
@interface NSApplication (BatchPrivate)
- (void)mineScheduleDisplay;
- (void)mineDispatchEventBatch:(NSEvent *)event mode:(NSString *)mode;
@end
static NSUInteger paints, updates, batches, actions, slowEvents;
static BOOL modalAction, timerFired, dispatchFired;
static BOOL diagnostics;
static int feeder;
static NSTimer *timer;
static NSMutableArray *order, *paintBatches;
static NSString *committed;
static NSWindow *currentWindow;
static void post(NSInteger kind, NSInteger value);
@interface BatchApp : NSApplication
@end
@implementation BatchApp
- (void)updateWindows {
    ++updates;
    [super updateWindows];
}
- (void)mineDispatchEventBatch:(NSEvent *)event mode:(NSString *)mode {
    ++batches;
    [super mineDispatchEventBatch:event mode:mode];
}
- (void)sendEvent:(NSEvent *)event {
    if (event.type == NSEventTypeKeyDown) {
        [order addObject:@((NSInteger)event.timestamp)];
        [super sendEvent:event];
        return;
    }
    if (event.type == NSEventTypeApplicationDefined) {
        if (event.subtype == 1) {
            [self stop:nil];
            return;
        }
        if (event.subtype == 5) {
            [self stopModalWithCode:73];
            return;
        }
        if (event.subtype == 6) {
            [self abortModal];
            return;
        }
        if (event.subtype == 3) {
            ++slowEvents;
            [order addObject:@(event.data1)];
            [currentWindow setViewsNeedDisplay:YES];
            if (slowEvents == 1 && feeder == 1) {
                timer = [[NSTimer timerWithTimeInterval:.005
                                                repeats:NO
                                                  block:^(NSTimer *t) {
                                                    timerFired = YES;
                                                    [NSApp stop:nil];
                                                  }] retain];
                [NSRunLoop.mainRunLoop addTimer:timer forMode:NSDefaultRunLoopMode];
            }
            if (slowEvents == 1 && feeder == 2)
                dispatch_async(dispatch_get_main_queue(), ^{
                  dispatchFired = YES;
                  [NSApp stop:nil];
                });
            struct timespec delay = {0, 2000000};
            nanosleep(&delay, NULL);
            if (feeder && slowEvents < 80)
                post(3, event.data1 + 1);
            else if (feeder)
                [self stop:nil];
            return;
        }
    }
    [super sendEvent:event];
}
@end
@interface HeadlessWindow : NSWindow
@end
@implementation HeadlessWindow
/* AppKit still performs its real dirty-bit/CPU bitmap draw, but never opens or
 * presents a native window: the backing _visible ivar remains false. */
- (BOOL)isVisible {
    return YES;
}
- (void)setViewsNeedDisplay:(BOOL)value {
    [super setViewsNeedDisplay:value];
    if (value)
        [NSApp mineScheduleDisplay];
}
- (void)makeKeyAndOrderFront:(id)sender {
    [self makeKeyWindow];
    [self setViewsNeedDisplay:YES];
}
@end
@interface PaintView : NSView
@end
@implementation PaintView
- (void)drawRect:(NSRect)rect {
    ++paints;
    [paintBatches addObject:@(batches)];
    [NSColor.whiteColor setFill];
    NSRectFill(rect);
}
@end
@interface Target : NSObject
@end
@implementation Target
- (void)commit:(NSTextField *)field {
    ++actions;
    [committed release];
    committed = [field.stringValue copy];
    if (modalAction)
        [NSApp stopModalWithCode:73];
    else
        [NSApp stop:nil];
}
@end
static void post(NSInteger kind, NSInteger value) {
    [NSApp postEvent:[NSEvent otherEventWithType:NSEventTypeApplicationDefined
                                        location:NSZeroPoint
                                   modifierFlags:0
                                       timestamp:value
                                    windowNumber:0
                                         context:nil
                                         subtype:kind
                                           data1:value
                                           data2:0]
             atStart:NO];
}
static NSEvent *take(void) {
    return [NSApp nextEventMatchingMask:NSEventMaskAny
                              untilDate:nil
                                 inMode:NSDefaultRunLoopMode
                                dequeue:YES];
}
static HeadlessWindow *window(void) {
    HeadlessWindow *w = [[[HeadlessWindow alloc] initWithContentRect:NSMakeRect(0, 0, 320, 70)
                                                           styleMask:NSWindowStyleMaskTitled
                                                             backing:NSBackingStoreBuffered
                                                               defer:YES] autorelease];
    w.releasedWhenClosed = NO;
    w.contentView = [[[PaintView alloc] initWithFrame:NSMakeRect(0, 0, 320, 70)] autorelease];
    currentWindow = w;
    return w;
}
static void reset(void) {
    paints = updates = batches = actions = slowEvents = 0;
    timerFired = dispatchFired = NO;
    feeder = 0;
    [order removeAllObjects];
    [paintBatches removeAllObjects];
}
static void key(NSWindow *w, NSString *s, NSUInteger code, NSUInteger index) {
    [NSApp postEvent:[NSEvent keyEventWithType:NSEventTypeKeyDown
                                            location:NSZeroPoint
                                       modifierFlags:0
                                           timestamp:index
                                        windowNumber:w.windowNumber
                                             context:nil
                                          characters:s
                         charactersIgnoringModifiers:s
                                           isARepeat:NO
                                             keyCode:code]
             atStart:NO];
}
static void burst(BOOL modal) {
    @autoreleasepool {
        HeadlessWindow *w = window();
        NSTextField *f = [NSTextField textFieldWithString:@""];
        f.frame = NSMakeRect(4, 4, 300, 26);
        [w.contentView addSubview:f];
        Target *t = [[[Target alloc] init] autorelease];
        f.target = t;
        f.action = @selector(commit:);
        [f selectText:nil];
        reset();
        modalAction = modal;
        NSString *path = @"/tmp/桌面/abcdefghijklmnopqrstuvwxyz0123456789-video.mp4";
        NSUInteger n = 0;
        for (NSUInteger i = 0; i < path.length; i++) {
            NSString *s = [path substringWithRange:NSMakeRange(i, 1)];
            key(w, s, 0, ++n);
        }
        key(w, @"\r", 36, ++n);
        post(2, 9001);
        if (modal)
            CHECK([NSApp runModalForWindow:w] == 73);
        else
            [NSApp run];
        CHECK(actions == 1 && [committed isEqual:path] && order.count == n);
        for (NSUInteger i = 0; i < n; i++)
            CHECK([order[i] unsignedIntegerValue] == i + 1);
        NSEvent *sentinel = take();
        CHECK(sentinel.subtype == 2 && sentinel.data1 == 9001 && !take());
        NSUInteger maxPaints = 0;
        for (NSNumber *b in paintBatches) {
            NSUInteger count = 0;
            for (NSNumber *c in paintBatches)
                if ([b isEqual:c])
                    count++;
            if (count > maxPaints)
                maxPaints = count;
        }
        CHECK(batches > 0 && paints <= batches && paints < n);
        if (batches)
            CHECK(maxPaints <= 1);
        if (diagnostics)
            printf(
                "{\"case\":\"%s\",\"events\":%lu,\"actions\":%lu,\"batches\":%lu,\"actual_paints\":"
                "%"
                "lu,\"update_calls\":%lu,\"max_paints_per_batch\":%lu,\"ordered_final_text\":true,"
                "\"stop_left_next_event\":true}\n",
                modal ? "modal-burst" : "burst", (unsigned long)n, (unsigned long)actions,
                (unsigned long)batches, (unsigned long)paints, (unsigned long)updates,
                (unsigned long)maxPaints);
        [w close];
        currentWindow = nil;
    }
}
static void deferredBurst(void) {
    @autoreleasepool {
        HeadlessWindow *w = window();
        NSTextField *f = [NSTextField textFieldWithString:@""];
        f.frame = NSMakeRect(4, 4, 300, 26);
        [w.contentView addSubview:f];
        [f selectText:nil];
        reset();
        for (unsigned i = 0; i < 48; i++)
            key(w, @"x", 0, i + 1);
        [NSRunLoop.mainRunLoop performBlock:^{
          post(1, 1);
        }];
        [NSApp run];
        CHECK(order.count == 48 && [(NSTextView *)f.currentEditor string].length == 48);
        NSUInteger max = 0;
        for (NSNumber *b in paintBatches) {
            NSUInteger n = 0;
            for (NSNumber *c in paintBatches)
                if ([b isEqual:c])
                    n++;
            if (n > max)
                max = n;
        }
        CHECK(batches > 0 && paints <= batches && paints < 48);
        if (batches)
            CHECK(max <= 1);
        if (diagnostics)
            printf(
                "{\"case\":\"deferred-burst\",\"events\":48,\"actual_paints\":%lu,\"batches\":%lu,"
                "\"update_calls\":%lu,\"max_paints_per_batch\":%lu,\"final_text_correct\":true}\n",
                (unsigned long)paints, (unsigned long)batches, (unsigned long)updates,
                (unsigned long)max);
        [w close];
        currentWindow = nil;
    }
}
static void continuous(int type) {
    @autoreleasepool {
        HeadlessWindow *w = window();
        reset();
        feeder = type;
        post(3, 1);
        [NSApp run];
        BOOL during = type == 1 ? timerFired : dispatchFired;
        NSUInteger seen = slowEvents, p = paints, b = batches;
        CHECK(seen > 0 && seen <= 80);
        CHECK(during && seen < 80 && b > 0 && p <= b);
        for (NSUInteger i = 0; i < seen; i++)
            CHECK([order[i] unsignedIntegerValue] == i + 1);
        NSEvent *left = take();
        if (seen < 80)
            CHECK(left.subtype == 3 && left.data1 == (NSInteger)seen + 1);
        else
            CHECK(!left);
        CHECK(!take());
        [timer invalidate];
        [timer release];
        timer = nil;
        /* Drain a starved baseline dispatch callback after recording its outcome. */
        for (unsigned i = 0; i < 8 && !dispatchFired && type == 2; i++)
            [NSRunLoop.mainRunLoop runMode:NSDefaultRunLoopMode beforeDate:NSDate.distantPast];
        if (diagnostics)
            printf(
                "{\"case\":\"continuous-%s\",\"events_before_stop\":%lu,\"actual_paints\":%lu,"
                "\"batches\":%lu,\"source_stopped_during_input\":%s,\"remaining_event_preserved\":"
                "true}\n",
                type == 1 ? "timer" : "dispatch", (unsigned long)seen, (unsigned long)p,
                (unsigned long)b, during ? "true" : "false");
        feeder = 0;
        [w close];
        currentWindow = nil;
    }
}
static void sessions(void) {
    @autoreleasepool {
        HeadlessWindow *w = window();
        reset();
        NSModalSession token = [NSApp beginModalSessionForWindow:w];
        for (unsigned i = 0; i < 40; i++)
            post(3, i + 1);
        CHECK([NSApp runModalSession:token] == NSModalResponseContinue);
        NSUInteger seen = slowEvents;
        CHECK(seen == 40 && order.count == 40);
        for (NSUInteger i = 0; i < seen; i++)
            CHECK([order[i] unsignedIntegerValue] == i + 1);
        CHECK(!take());
        // With no pending event this returns without waiting for a new event.
        CHECK([NSApp runModalSession:token] == NSModalResponseContinue && slowEvents == 40);
        [NSApp stopModalWithCode:73];
        CHECK([NSApp runModalSession:token] == 73);
        [NSApp endModalSession:token];
        NSEvent *e;
        if (diagnostics)
            printf("{\"case\":\"modal-session-drain\",\"processed\":%lu,\"queued_remaining\":0,"
                   "\"order_preserved\":true,\"empty_call_returned\":true}\n",
                   (unsigned long)seen);
        for (unsigned abortIndex = 0; abortIndex < 2; ++abortIndex) {
            reset();
            token = [NSApp beginModalSessionForWindow:w];
            post(3, 1);
            post(abortIndex ? 6 : 5, 1);
            post(2, 9010 + abortIndex);
            CHECK([NSApp runModalSession:token] == (abortIndex ? NSModalResponseAbort : 73));
            CHECK(slowEvents == 1 && order.count == 1 && [order[0] unsignedIntegerValue] == 1);
            [NSApp endModalSession:token];
            e = take();
            CHECK(e.subtype == 2 && e.data1 == 9010 + abortIndex && !take());
        }
        if (diagnostics)
            puts("{\"case\":\"modal-session-stop-abort\",\"next_event_preserved\":true}");
        post(6, 1);
        post(2, 9002);
        CHECK([NSApp runModalForWindow:w] == NSModalResponseAbort);
        e = take();
        CHECK(e.subtype == 2 && e.data1 == 9002 && !take());
        [w close];
        currentWindow = nil;
    }
}
int main(int argc, char **argv) {
    diagnostics = argc > 1 && !strcmp(argv[1], "--diagnostics");
    setenv("MINE_GPU_UI", "0", 1);
    setenv("MINE_BACKING_SCALE", "1", 1);
    setenv("WAYLAND_DISPLAY", "/tmp/mine-event-batch-no-display", 1);
    @try {
        @autoreleasepool {
            [BatchApp sharedApplication];
            order = [NSMutableArray new];
            paintBatches = [NSMutableArray new];
            burst(NO);
            burst(YES);
            deferredBurst();
            continuous(1);
            continuous(2);
            sessions();
            [committed release];
            [order release];
            [paintBatches release];
            puts("event-batch:ordered text/actions real bitmap paints deferred block timer "
                 "dispatch stop abort modal-session");
        }
        return 0;
    } @catch (NSException *e) {
        fprintf(stderr, "%s:%s\n", e.name.UTF8String, e.reason.UTF8String);
        return 1;
    }
}
