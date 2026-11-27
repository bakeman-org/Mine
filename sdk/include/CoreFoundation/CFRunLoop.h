/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreFoundation/CFString.h>
#include <CoreFoundation/CFDate.h>
#ifdef __cplusplus
extern "C" {
#endif
typedef CFOptionFlags CFRunLoopActivity;
typedef CFStringRef CFRunLoopMode;
typedef struct __CFRunLoop *CFRunLoopRef;
typedef struct __CFRunLoopSource *CFRunLoopSourceRef;
typedef struct __CFRunLoopObserver *CFRunLoopObserverRef;
typedef struct __CFRunLoopTimer *CFRunLoopTimerRef;
enum {
    kCFRunLoopRunFinished = 1,
    kCFRunLoopRunStopped,
    kCFRunLoopRunTimedOut,
    kCFRunLoopRunHandledSource
};
enum {
    kCFRunLoopEntry = 1,
    kCFRunLoopBeforeTimers = 2,
    kCFRunLoopBeforeSources = 4,
    kCFRunLoopBeforeWaiting = 32,
    kCFRunLoopAfterWaiting = 64,
    kCFRunLoopExit = 128,
    kCFRunLoopAllActivities = 0x0fffffff
};
typedef struct {
    CFIndex version;
    void *info;
    const void *(*retain)(const void *);
    void (*release)(const void *);
    CFStringRef (*copyDescription)(const void *);
    Boolean (*equal)(const void *, const void *);
    CFHashCode (*hash)(const void *);
    void (*schedule)(void *, CFRunLoopRef, CFStringRef);
    void (*cancel)(void *, CFRunLoopRef, CFStringRef);
    void (*perform)(void *);
} CFRunLoopSourceContext;
typedef struct {
    CFIndex version;
    void *info;
    const void *(*retain)(const void *);
    void (*release)(const void *);
    CFStringRef (*copyDescription)(const void *);
} CFRunLoopObserverContext;
typedef void (*CFRunLoopObserverCallBack)(CFRunLoopObserverRef, CFRunLoopActivity, void *);
typedef struct {
    CFIndex version;
    void *info;
    const void *(*retain)(const void *);
    void (*release)(const void *);
    CFStringRef (*copyDescription)(const void *);
} CFRunLoopTimerContext;
typedef void (*CFRunLoopTimerCallBack)(CFRunLoopTimerRef, void *);
extern CFStringRef const kCFRunLoopDefaultMode, kCFRunLoopCommonModes;
CFRunLoopRef CFRunLoopGetCurrent(void);
CFRunLoopRef CFRunLoopGetMain(void);
CFStringRef CFRunLoopCopyCurrentMode(CFRunLoopRef);
void CFRunLoopAddCommonMode(CFRunLoopRef, CFStringRef);
void CFRunLoopRun(void);
SInt32 CFRunLoopRunInMode(CFStringRef, CFTimeInterval, Boolean);
void CFRunLoopStop(CFRunLoopRef);
void CFRunLoopWakeUp(CFRunLoopRef);
Boolean CFRunLoopIsWaiting(CFRunLoopRef);
CFRunLoopSourceRef CFRunLoopSourceCreate(CFAllocatorRef, CFIndex, CFRunLoopSourceContext *);
void CFRunLoopAddSource(CFRunLoopRef, CFRunLoopSourceRef, CFStringRef);
void CFRunLoopRemoveSource(CFRunLoopRef, CFRunLoopSourceRef, CFStringRef);
Boolean CFRunLoopContainsSource(CFRunLoopRef, CFRunLoopSourceRef, CFStringRef);
void CFRunLoopSourceSignal(CFRunLoopSourceRef);
void CFRunLoopSourceInvalidate(CFRunLoopSourceRef);
Boolean CFRunLoopSourceIsValid(CFRunLoopSourceRef);
CFRunLoopObserverRef CFRunLoopObserverCreate(CFAllocatorRef, CFOptionFlags, Boolean, CFIndex,
                                             CFRunLoopObserverCallBack, CFRunLoopObserverContext *);
#if __has_feature(blocks)
CFRunLoopObserverRef CFRunLoopObserverCreateWithHandler(CFAllocatorRef,CFOptionFlags,Boolean,CFIndex,
                                                        void (^)(CFRunLoopObserverRef,CFRunLoopActivity));
void CFRunLoopPerformBlock(CFRunLoopRef,CFTypeRef mode,void (^)(void));
#endif
void CFRunLoopAddObserver(CFRunLoopRef, CFRunLoopObserverRef, CFStringRef);
void CFRunLoopRemoveObserver(CFRunLoopRef, CFRunLoopObserverRef, CFStringRef);
Boolean CFRunLoopContainsObserver(CFRunLoopRef, CFRunLoopObserverRef, CFStringRef);
void CFRunLoopObserverInvalidate(CFRunLoopObserverRef);
Boolean CFRunLoopObserverIsValid(CFRunLoopObserverRef);
CFTypeID CFRunLoopTimerGetTypeID(void);
CFRunLoopTimerRef CFRunLoopTimerCreate(CFAllocatorRef, CFAbsoluteTime, CFTimeInterval, CFOptionFlags,
                                      CFIndex, CFRunLoopTimerCallBack, CFRunLoopTimerContext *);
#if __BLOCKS__
CFRunLoopTimerRef CFRunLoopTimerCreateWithHandler(CFAllocatorRef, CFAbsoluteTime, CFTimeInterval,
                                                 CFOptionFlags, CFIndex, void (^)(CFRunLoopTimerRef));
#endif
void CFRunLoopAddTimer(CFRunLoopRef, CFRunLoopTimerRef, CFStringRef);
void CFRunLoopRemoveTimer(CFRunLoopRef, CFRunLoopTimerRef, CFStringRef);
Boolean CFRunLoopContainsTimer(CFRunLoopRef, CFRunLoopTimerRef, CFStringRef);
CFAbsoluteTime CFRunLoopTimerGetNextFireDate(CFRunLoopTimerRef);
void CFRunLoopTimerSetNextFireDate(CFRunLoopTimerRef, CFAbsoluteTime);
CFTimeInterval CFRunLoopTimerGetInterval(CFRunLoopTimerRef);
CFTimeInterval CFRunLoopTimerGetTolerance(CFRunLoopTimerRef);
void CFRunLoopTimerSetTolerance(CFRunLoopTimerRef, CFTimeInterval);
Boolean CFRunLoopTimerDoesRepeat(CFRunLoopTimerRef);
void CFRunLoopTimerInvalidate(CFRunLoopTimerRef);
Boolean CFRunLoopTimerIsValid(CFRunLoopTimerRef);
#ifdef __cplusplus
}
#endif
