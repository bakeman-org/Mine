/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <CoreFoundation/CFRunLoop.h>
#import <Foundation/Foundation.h>
#include <pthread.h>
#include <unistd.h>

typedef struct {
    CFRunLoopRef loop;
    CFRunLoopSourceRef source;
    CFStringRef mode;
    int calls, scheduled, cancelled;
} State;
static void scheduled(void *info, CFRunLoopRef loop, CFStringRef mode) {
    State *s = info;
    CHECK(loop == s->loop);
    s->scheduled++;
}
static void cancelled(void *info, CFRunLoopRef loop, CFStringRef mode) {
    State *s = info;
    CHECK(loop == s->loop);
    s->cancelled++;
}
static void perform(void *info) {
    State *s = info;
    CHECK(CFRunLoopGetCurrent() == CFRunLoopGetMain());
    CFStringRef mode = CFRunLoopCopyCurrentMode(s->loop);
    CHECK([(NSString *)mode isEqual:(NSString *)s->mode]);
    CFRelease(mode);
    s->calls++;
}
static void *sender(void *info) {
    State *s = info;
    for (int i = 0; i < 2000 && !CFRunLoopIsWaiting(s->loop); ++i)
        usleep(1000);
    CHECK(CFRunLoopIsWaiting(s->loop));
    CFRunLoopSourceSignal(s->source);
    CFRunLoopSourceSignal(s->source);
    CFRunLoopWakeUp(s->loop);
    return NULL;
}
static void nested(void *info) {
    State *s = info;
    CFRunLoopStop(s->loop);
}
static void enterNested(CFRunLoopObserverRef observer, CFRunLoopActivity activity, void *info) {
    State *s = info;
    CFStringRef inner = (CFStringRef) @"inner";
    CFRunLoopSourceContext sc = {.info = s, .perform = nested};
    CFRunLoopSourceRef src = CFRunLoopSourceCreate(NULL, 0, &sc);
    CFRunLoopAddSource(s->loop, src, inner);
    CFRunLoopSourceSignal(src);
    CHECK(CFRunLoopRunInMode(inner, 2, 0) == kCFRunLoopRunStopped);
    CFRunLoopSourceInvalidate(src);
    CFRelease(src);
}
int main(void) {
    @autoreleasepool {
        State s = {.loop = CFRunLoopGetMain(), .mode = (CFStringRef) @"mine.mixed"};
        CHECK(s.loop == [NSRunLoop.currentRunLoop getCFRunLoop]);
        CFRunLoopSourceContext sc = {
            .info = &s, .schedule = scheduled, .cancel = cancelled, .perform = perform};
        s.source = CFRunLoopSourceCreate(NULL, 0, &sc);
        CFRunLoopAddSource(s.loop, s.source, s.mode);
        CFRunLoopAddSource(s.loop, s.source, s.mode);
        CHECK(s.scheduled == 1 && CFRunLoopContainsSource(s.loop, s.source, s.mode));
        CFRunLoopObserverContext oc = {.info = &s};
        CFRunLoopObserverRef observer =
            CFRunLoopObserverCreate(NULL, kCFRunLoopEntry, 0, 0, enterNested, &oc);
        CFRunLoopAddObserver(s.loop, observer, s.mode);
        pthread_t thread;
        CHECK(!pthread_create(&thread, NULL, sender, &s));
        CHECK([NSRunLoop.currentRunLoop runMode:(NSString *)s.mode
                                     beforeDate:[NSDate dateWithTimeIntervalSinceNow:5]]);
        CHECK(!pthread_join(thread, NULL) && s.calls == 1 && !CFRunLoopObserverIsValid(observer));
        CHECK(CFRunLoopRunInMode(s.mode, .01, 1) == kCFRunLoopRunTimedOut && s.calls == 1);
        CFRunLoopSourceInvalidate(s.source);
        CHECK(!CFRunLoopContainsSource(s.loop, s.source, s.mode) &&
              !CFRunLoopSourceIsValid(s.source));
        CHECK(s.cancelled == 1 && CFRunLoopRunInMode(s.mode, 1, 1) == kCFRunLoopRunFinished);
        CFRelease(observer);
        CFRelease(s.source);
    }
    puts("cf-nsrunloop:identity delivery coalescing nested-stop timeout invalidation");
    return 0;
}
