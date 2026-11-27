#include <string.h>
#include <math.h>
/* SPDX-License-Identifier: MIT
 * Mine's C ABI over Foundation's per-thread scheduler and Objective-C storage. */
#import "../Foundation/MineRunLoop.h"
#import <CoreFoundation/CFRunLoop.h>
#import "CFPrivate.h"
#import <Foundation/NSArray.h>
#import <Foundation/NSString.h>
#import <Foundation/NSTimer.h>
#import <Block.h>

CFStringRef const kCFRunLoopDefaultMode = (CFStringRef) @"kCFRunLoopDefaultMode";
CFStringRef const kCFRunLoopCommonModes = (CFStringRef) @"kCFRunLoopCommonModes";

CFTypeRef CFRetain(CFTypeRef value) {
    return (CFTypeRef)[(id)value retain];
}
CFIndex CFGetRetainCount(CFTypeRef value) {
    NSUInteger count=[(id)value retainCount];
    return count>NSIntegerMax ? NSIntegerMax : (CFIndex)count;
}
void CFRelease(CFTypeRef value) {
    [(id)value release];
}
CFTypeRef CFMakeCollectable(CFTypeRef value) {
    // Mine uses reference counting on every supported macOS profile.
    return value;
}
CFStringRef CFStringCreateWithCString(CFAllocatorRef allocator, const char *bytes,
                                      CFStringEncoding encoding) {
    if (!bytes) return NULL;
    return CFStringCreateWithBytes(allocator,(const UInt8 *)bytes,(CFIndex)strlen(bytes),encoding,0);
}

@interface MineCFSource : MineRunLoopParticipant {
  @public
    CFRunLoopSourceContext context;
}
@end
@implementation MineCFSource
- (void)performActivity:(NSUInteger)activity {
    context.perform(context.info);
}
- (void)scheduled:(BOOL)added onLoop:(NSRunLoop *)loop mode:(NSString *)mode {
    void (*change)(void *, CFRunLoopRef, CFStringRef) = added ? context.schedule : context.cancel;
    if (change)
        change(context.info, (CFRunLoopRef)loop, (CFStringRef)mode);
}
- (void)dealloc {
    if (context.release)
        context.release(context.info);
    [super dealloc];
}
@end
@interface MineCFObserver : MineRunLoopParticipant {
  @public
    CFRunLoopObserverContext context;
    CFRunLoopObserverCallBack callback;
}
@end
@implementation MineCFObserver
- (void)performActivity:(NSUInteger)activity {
    callback((CFRunLoopObserverRef)self, activity, context.info);
}
- (void)dealloc {
    if (context.release)
        context.release(context.info);
    [super dealloc];
}
@end

CFRunLoopRef CFRunLoopGetCurrent(void) {
    return (CFRunLoopRef)[NSRunLoop currentRunLoop];
}
CFRunLoopRef CFRunLoopGetMain(void) {
    return (CFRunLoopRef)[NSRunLoop mainRunLoop];
}
CFStringRef CFRunLoopCopyCurrentMode(CFRunLoopRef loop) {
    return (CFStringRef)[[(NSRunLoop *)loop currentMode] copy];
}
void CFRunLoopAddCommonMode(CFRunLoopRef loop, CFStringRef mode) {
    [(NSRunLoop *)loop mineAddCommonMode:(NSString *)mode];
}
SInt32 CFRunLoopRunInMode(CFStringRef mode, CFTimeInterval seconds, Boolean one) {
    return [[NSRunLoop currentRunLoop] mineRunMode:(NSString *)mode
                                           seconds:seconds
                                 returnAfterSource:one];
}
void CFRunLoopRun(void) {
    while (CFRunLoopRunInMode(kCFRunLoopDefaultMode, 1.0e10, 0) == kCFRunLoopRunTimedOut) {
    }
}
void CFRunLoopWakeUp(CFRunLoopRef loop) {
    [(NSRunLoop *)loop mineWake];
}
void CFRunLoopStop(CFRunLoopRef loop) {
    [(NSRunLoop *)loop mineStop];
}
Boolean CFRunLoopIsWaiting(CFRunLoopRef loop) {
    return [(NSRunLoop *)loop mineIsWaiting];
}

CFRunLoopSourceRef CFRunLoopSourceCreate(CFAllocatorRef allocator, CFIndex order,
                                         CFRunLoopSourceContext *context) {
    if (!mineCFSystemAllocator(allocator) || !context || context->version != 0 || !context->perform)
        return NULL;
    MineCFSource *p = [MineCFSource new];
    p->order = order;
    p->context = *context;
    if (context->retain)
        p->context.info = (void *)context->retain(context->info);
    return (CFRunLoopSourceRef)p;
}
void CFRunLoopSourceSignal(CFRunLoopSourceRef s) {
    [(MineCFSource *)s signalSource];
}
void CFRunLoopSourceInvalidate(CFRunLoopSourceRef s) {
    [(MineCFSource *)s invalidate];
}
Boolean CFRunLoopSourceIsValid(CFRunLoopSourceRef s) {
    return [(MineCFSource *)s isValid];
}
void CFRunLoopAddSource(CFRunLoopRef l, CFRunLoopSourceRef s, CFStringRef m) {
    [(NSRunLoop *)l mineRegister:(MineCFSource *)s mode:(NSString *)m];
}
void CFRunLoopRemoveSource(CFRunLoopRef l, CFRunLoopSourceRef s, CFStringRef m) {
    [(NSRunLoop *)l mineRemove:(MineCFSource *)s mode:(NSString *)m];
}
Boolean CFRunLoopContainsSource(CFRunLoopRef l, CFRunLoopSourceRef s, CFStringRef m) {
    return [(NSRunLoop *)l mineContains:(MineCFSource *)s mode:(NSString *)m];
}
CFRunLoopObserverRef CFRunLoopObserverCreate(CFAllocatorRef allocator, CFOptionFlags activities,
                                             Boolean repeats, CFIndex order,
                                             CFRunLoopObserverCallBack callback,
                                             CFRunLoopObserverContext *context) {
    if (!mineCFSystemAllocator(allocator) || !callback || (context && context->version != 0))
        return NULL;
    MineCFObserver *p = [MineCFObserver new];
    p->observer = YES;
    p->order = order;
    p->activities = activities;
    p->repeats = repeats;
    p->callback = callback;
    if (context) {
        p->context = *context;
        if (context->retain)
            p->context.info = (void *)context->retain(context->info);
    }
    return (CFRunLoopObserverRef)p;
}
void CFRunLoopObserverInvalidate(CFRunLoopObserverRef o) {
    [(MineCFObserver *)o invalidate];
}
Boolean CFRunLoopObserverIsValid(CFRunLoopObserverRef o) {
    return [(MineCFObserver *)o isValid];
}
void CFRunLoopAddObserver(CFRunLoopRef l, CFRunLoopObserverRef o, CFStringRef m) {
    [(NSRunLoop *)l mineRegister:(MineCFObserver *)o mode:(NSString *)m];
}
void CFRunLoopRemoveObserver(CFRunLoopRef l, CFRunLoopObserverRef o, CFStringRef m) {
    [(NSRunLoop *)l mineRemove:(MineCFObserver *)o mode:(NSString *)m];
}
Boolean CFRunLoopContainsObserver(CFRunLoopRef l, CFRunLoopObserverRef o, CFStringRef m) {
    return [(NSRunLoop *)l mineContains:(MineCFObserver *)o mode:(NSString *)m];
}


/* NSTimer copies the callback block before releasing the scheduler lock.
 * Keeping the owned context in that block also covers concurrent invalidation. */
@interface MineCFTimerContext : NSObject {
  @public
    CFRunLoopTimerContext context;
}
@end
@implementation MineCFTimerContext
- (void)dealloc {
    if (context.release)
        context.release(context.info);
    [super dealloc];
}
@end

CFTypeID CFRunLoopTimerGetTypeID(void) {
    return (CFTypeID)NSTimer.class;
}
CFRunLoopTimerRef CFRunLoopTimerCreate(CFAllocatorRef allocator, CFAbsoluteTime date,
                                      CFTimeInterval interval, CFOptionFlags flags, CFIndex order,
                                      CFRunLoopTimerCallBack callback, CFRunLoopTimerContext *context) {
    (void)flags;
    (void)order;
    if (!mineCFSystemAllocator(allocator) || !isfinite(date) || !isfinite(interval) ||
        !callback || (context && context->version != 0))
        return NULL;
    MineCFTimerContext *owner = [MineCFTimerContext new];
    if (context) {
        owner->context = *context;
        if (context->retain)
            owner->context.info = (void *)context->retain(context->info);
    }
    NSDate *fireDate = [NSDate dateWithTimeIntervalSinceReferenceDate:date];
    NSTimer *timer = [[NSTimer alloc] initWithFireDate:fireDate interval:interval
                                             repeats:interval > 0 block:^(NSTimer *firing) {
        CFRunLoopTimerContext current = owner->context;
        void *info = current.retain ? (void *)current.retain(current.info) : current.info;
        @try {
            callback((CFRunLoopTimerRef)firing, info);
        } @finally {
            if (current.retain && current.release)
                current.release(info);
        }
    }];
    [owner release];
    return (CFRunLoopTimerRef)timer;
}
static const void *retainRunLoopBlock(const void *info) { return Block_copy((void *)info); }
static void releaseRunLoopBlock(const void *info) { Block_release((void *)info); }
static void performObserverBlock(CFRunLoopObserverRef observer,CFRunLoopActivity activity,void *info) {
    ((void (^)(CFRunLoopObserverRef,CFRunLoopActivity))info)(observer,activity);
}
CFRunLoopObserverRef CFRunLoopObserverCreateWithHandler(CFAllocatorRef allocator,CFOptionFlags activities,
        Boolean repeats,CFIndex order,void (^block)(CFRunLoopObserverRef,CFRunLoopActivity)) {
    if (!block) return NULL;
    CFRunLoopObserverContext context = {0,(void *)block,retainRunLoopBlock,releaseRunLoopBlock,NULL};
    return CFRunLoopObserverCreate(allocator,activities,repeats,order,performObserverBlock,&context);
}
void CFRunLoopPerformBlock(CFRunLoopRef loop,CFTypeRef mode,void (^block)(void)) {
    if (!loop || !mode || !block) return;
    id value = (id)mode;
    if ([value isKindOfClass:NSString.class]) [(NSRunLoop *)loop performInModes:@[value] block:block];
    else if ([value isKindOfClass:NSArray.class]) [(NSRunLoop *)loop performInModes:value block:block];
}
static void performTimerBlock(CFRunLoopTimerRef timer, void *info) {
    ((void (^)(CFRunLoopTimerRef))info)(timer);
}
CFRunLoopTimerRef CFRunLoopTimerCreateWithHandler(CFAllocatorRef allocator, CFAbsoluteTime date,
                                                 CFTimeInterval interval, CFOptionFlags flags, CFIndex order,
                                                 void (^block)(CFRunLoopTimerRef)) {
    if (!block) return NULL;
    void *copied = Block_copy(block);
    CFRunLoopTimerContext context = {0, copied, retainRunLoopBlock, releaseRunLoopBlock, NULL};
    CFRunLoopTimerRef timer = CFRunLoopTimerCreate(allocator, date, interval, flags, order, performTimerBlock, &context);
    Block_release(copied);
    return timer;
}
void CFRunLoopAddTimer(CFRunLoopRef loop, CFRunLoopTimerRef timer, CFStringRef mode) {
    if (timer && mode)
        [(NSRunLoop *)loop addTimer:(NSTimer *)timer forMode:(NSString *)mode];
}
void CFRunLoopRemoveTimer(CFRunLoopRef loop, CFRunLoopTimerRef timer, CFStringRef mode) {
    [(NSRunLoop *)loop mineRemoveTimer:(NSTimer *)timer mode:(NSString *)mode];
}
Boolean CFRunLoopContainsTimer(CFRunLoopRef loop, CFRunLoopTimerRef timer, CFStringRef mode) {
    return [(NSRunLoop *)loop mineContainsTimer:(NSTimer *)timer mode:(NSString *)mode];
}
CFAbsoluteTime CFRunLoopTimerGetNextFireDate(CFRunLoopTimerRef timer) {
    NSTimer *object = (NSTimer *)timer;
    return object.valid ? object.fireDate.timeIntervalSinceReferenceDate : 0;
}
void CFRunLoopTimerSetNextFireDate(CFRunLoopTimerRef timer, CFAbsoluteTime date) {
    NSTimer *object = (NSTimer *)timer;
    if (isfinite(date) && object.valid)
        object.fireDate = [NSDate dateWithTimeIntervalSinceReferenceDate:date];
}
CFTimeInterval CFRunLoopTimerGetInterval(CFRunLoopTimerRef timer) {
    return [(NSTimer *)timer timeInterval];
}
CFTimeInterval CFRunLoopTimerGetTolerance(CFRunLoopTimerRef timer) {
    return [(NSTimer *)timer tolerance];
}
void CFRunLoopTimerSetTolerance(CFRunLoopTimerRef timer, CFTimeInterval tolerance) {
    [(NSTimer *)timer setTolerance:tolerance];
}
Boolean CFRunLoopTimerDoesRepeat(CFRunLoopTimerRef timer) {
    return CFRunLoopTimerGetInterval(timer) > 0;
}
void CFRunLoopTimerInvalidate(CFRunLoopTimerRef timer) {
    [(NSTimer *)timer invalidate];
}
Boolean CFRunLoopTimerIsValid(CFRunLoopTimerRef timer) {
    return [(NSTimer *)timer isValid];
}

