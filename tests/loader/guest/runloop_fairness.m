/* SPDX-License-Identifier: MIT -- public NS/CFRunLoop fairness and contract oracle. */
#import <CoreFoundation/CFRunLoop.h>
#import <Foundation/Foundation.h>
#include <dispatch/dispatch.h>
#import <objc/runtime.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#define CHECK(x)                                                                                   \
    do {                                                                                           \
        if (!(x)) {                                                                                \
            fprintf(stderr, "runloop-fairness:%d:%s\n", __LINE__, #x);                             \
            abort();                                                                               \
        }                                                                                          \
    } while (0)
static BOOL chainRunning, chainQueued, diagnostics;
static NSUInteger chainCalls, dispatchCalls, entryCalls, exitCalls, beforeWaiting, afterWaiting;
static void queueChain(void) {
    chainQueued = YES;
    [NSRunLoop.mainRunLoop performBlock:^{
      chainQueued = NO;
      ++chainCalls;
      if (chainRunning)
          queueChain();
    }];
}
static BOOL chainRound(NSUInteger target) {
    chainCalls = 0;
    chainRunning = YES;
    queueChain();
    __block NSUInteger seen = 0;
    dispatch_async(dispatch_get_main_queue(), ^{
      seen = chainCalls;
      ++dispatchCalls;
    });
    NSUInteger steps = 0;
    while (dispatchCalls < target && steps < 16) {
        ++steps;
        [NSRunLoop.mainRunLoop runMode:NSDefaultRunLoopMode beforeDate:NSDate.distantPast];
    }
    BOOL fair = dispatchCalls == target;
    if (diagnostics)
        printf("{\"case\":\"ready-chain-dispatch-%lu\",\"within_16_turns\":%s,\"turns\":%lu,"
               "\"local_calls_at_dispatch\":%lu}\n",
               (unsigned long)target, fair ? "true" : "false", (unsigned long)steps,
               (unsigned long)seen);
    chainRunning = NO;
    for (unsigned i = 0; i < 16 && (chainQueued || dispatchCalls < target); i++)
        [NSRunLoop.mainRunLoop runMode:NSDefaultRunLoopMode beforeDate:NSDate.distantPast];
    CHECK(!chainQueued && dispatchCalls == target);
    return fair;
}
static void observe(CFRunLoopObserverRef o, CFRunLoopActivity a, void *info) {
    if (a == kCFRunLoopEntry)
        ++entryCalls;
    if (a == kCFRunLoopExit)
        ++exitCalls;
    if (a == kCFRunLoopBeforeWaiting)
        ++beforeWaiting;
    if (a == kCFRunLoopAfterWaiting)
        ++afterWaiting;
}
typedef struct {
    int value;
    int *count, *order;
} Ordered;
static void ordered(void *info) {
    Ordered *s = info;
    s->order[(*s->count)++] = s->value;
}
typedef struct {
    CFRunLoopSourceRef source;
    int calls;
} Repeater;
static void repeated(void *info) {
    Repeater *s = info;
    ++s->calls;
    CFRunLoopSourceSignal(s->source);
    CFRunLoopWakeUp(CFRunLoopGetMain());
}
int main(int argc, char **argv) {
    @autoreleasepool {
        diagnostics = argc > 1 && !strcmp(argv[1], "--diagnostics");
        NSRunLoop *loop = NSRunLoop.mainRunLoop;
        CFRunLoopRef cf = CFRunLoopGetMain();
        CFRunLoopObserverRef observer =
            CFRunLoopObserverCreate(NULL, kCFRunLoopAllActivities, 1, 0, observe, NULL);
        CFRunLoopAddObserver(cf, observer, kCFRunLoopDefaultMode);
        BOOL first = chainRound(1), second = chainRound(2);
        CHECK(first && second);
        CHECK(entryCalls == exitCalls && beforeWaiting == 0 && afterWaiting == 0);
        __block NSUInteger privateCalls = 0;
        NSUInteger before = dispatchCalls;
        dispatch_async(dispatch_get_main_queue(), ^{
          ++dispatchCalls;
        });
        [loop performInModes:@[ @"isolated" ]
                       block:^{
                         ++privateCalls;
                       }];
        for (unsigned i = 0; i < 4; i++)
            [loop runMode:@"isolated" beforeDate:NSDate.distantPast];
        CHECK(privateCalls == 1 && dispatchCalls == before);
        for (unsigned i = 0; i < 16 && dispatchCalls == before; i++)
            [loop runMode:NSDefaultRunLoopMode beforeDate:NSDate.distantPast];
        CHECK(dispatchCalls == before + 1);
        CFRunLoopRemoveObserver(cf, observer, kCFRunLoopDefaultMode);
        CFRelease(observer);
        int count = 0, order[3] = {};
        Ordered states[] = {{7, &count, order}, {-3, &count, order}, {2, &count, order}};
        CFRunLoopSourceRef sources[3];
        CFStringRef mode = (CFStringRef) @"ordered";
        for (unsigned i = 0; i < 3; i++) {
            CFRunLoopSourceContext c = {.info = &states[i], .perform = ordered};
            sources[i] = CFRunLoopSourceCreate(NULL, states[i].value, &c);
            CFRunLoopAddSource(cf, sources[i], mode);
            CFRunLoopSourceSignal(sources[i]);
        }
        for (unsigned i = 0; i < 3; i++)
            CHECK(CFRunLoopRunInMode(mode, .1, 1) == kCFRunLoopRunHandledSource &&
                  count == (int)i + 1);
        CHECK(order[0] == -3 && order[1] == 2 && order[2] == 7);
        for (unsigned i = 0; i < 3; i++) {
            CFRunLoopSourceInvalidate(sources[i]);
            CFRelease(sources[i]);
        }
        CHECK(CFRunLoopRunInMode(mode, 0, 1) == kCFRunLoopRunFinished);
        Repeater repeat = {0};
        CFRunLoopSourceContext rc = {.info = &repeat, .perform = repeated};
        repeat.source = CFRunLoopSourceCreate(NULL, 0, &rc);
        CFRunLoopAddSource(cf, repeat.source, kCFRunLoopDefaultMode);
        CFRunLoopSourceSignal(repeat.source);
        NSUInteger target = dispatchCalls + 1;
        dispatch_async(dispatch_get_main_queue(), ^{
          ++dispatchCalls;
        });
        NSUInteger turns = 0;
        while (dispatchCalls < target && turns < 16) {
            ++turns;
            CHECK(CFRunLoopRunInMode(kCFRunLoopDefaultMode, .1, 1) == kCFRunLoopRunHandledSource);
        }
        BOOL sourceFair = dispatchCalls == target;
        CHECK(sourceFair);
        if (diagnostics)
            printf("{\"case\":\"source0-dispatch\",\"within_16_turns\":%s,\"turns\":%lu,\"source_"
                   "calls\":%d}\n",
                   sourceFair ? "true" : "false", (unsigned long)turns, repeat.calls);
        CFRunLoopSourceInvalidate(repeat.source);
        CFRelease(repeat.source);
        for (unsigned i = 0; i < 16 && dispatchCalls < target; i++)
            [loop runMode:NSDefaultRunLoopMode beforeDate:NSDate.distantPast];
        CHECK(dispatchCalls == target);
        entryCalls = exitCalls = beforeWaiting = afterWaiting = 0;
        CFStringRef waitMode = (CFStringRef) @"waiting";
        observer = CFRunLoopObserverCreate(NULL, kCFRunLoopAllActivities, 1, 0, observe, NULL);
        CFRunLoopAddObserver(cf, observer, waitMode);
        NSTimer *t = [NSTimer timerWithTimeInterval:.005
                                            repeats:NO
                                              block:^(NSTimer *t) {
                                                CFRunLoopStop(cf);
                                              }];
        [loop addTimer:t forMode:(NSString *)waitMode];
        CHECK(CFRunLoopRunInMode(waitMode, .2, 0) == kCFRunLoopRunStopped);
        CHECK(beforeWaiting > 0 && beforeWaiting == afterWaiting && entryCalls == exitCalls &&
              loop.currentMode == nil);
        CFRunLoopObserverInvalidate(observer);
        CFRelease(observer);
        if (diagnostics)
            printf("{\"NSRunLoop_instance_size\":%lu}\n",
                   (unsigned long)class_getInstanceSize(NSRunLoop.class));
        puts("runloop-fairness:mode-isolation source0-order returnAfterSource observer-wait-pairs "
             "stop oneshot-rearm");
    }
    return 0;
}
