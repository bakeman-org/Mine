/* SPDX-License-Identifier: MIT */
#import "FoundationPrivate.h"
#import <Foundation/Foundation.h>
#include <dispatch/dispatch.h>
#include <math.h>
#import <objc/message.h>
#include <string.h>
#include <unistd.h>

@interface MineAppleHandler : NSObject
@property(retain) id target;
@property SEL action;
@end
@implementation MineAppleHandler
- (void)dealloc {
    [_target release];
    [super dealloc];
}
@end
@interface MineAppleDelivery : NSObject {
  @public
    NSAppleEventDescriptor *request, *reply;
    NSAppleEventManagerSuspensionID identifier;
    BOOL suspended, finished, queueReply;
    dispatch_semaphore_t completion;
}
@end
@implementation MineAppleDelivery
- (instancetype)init {
    if ((self = [super init]))
        completion = dispatch_semaphore_create(0);
    return self;
}
- (void)dealloc {
    [request release];
    [reply release];
    dispatch_release(completion);
    [super dealloc];
}
@end
static NSNumber *handlerKey(AEEventClass c, AEEventID e) {
    return @(((uint64_t)c << 32) | e);
}
static NSMutableArray *eventStack(void) {
    static NSString *const key = @"org.mine.Foundation.AppleEventStack";
    NSMutableDictionary *dict = NSThread.currentThread.threadDictionary;
    NSMutableArray *stack = dict[key];
    if (!stack)
        dict[key] = stack = [NSMutableArray array];
    return stack;
}
static NSAppleEventDescriptor *sendError(NSError **error, NSInteger code) {
    if (error)
        *error = [NSError errorWithDomain:NSOSStatusErrorDomain code:code userInfo:nil];
    return nil;
}
static BOOL addressesThisProcess(NSAppleEventDescriptor *d) {
    if (d.descriptorType == typeKernelProcessID && d.data.length == sizeof(pid_t)) {
        pid_t p;
        [d.data getBytes:&p length:sizeof(p)];
        return p == getpid();
    }
    if (d.descriptorType == typeApplicationBundleID)
        return d.stringValue && [d.stringValue isEqual:NSBundle.mainBundle.bundleIdentifier];
    return NO;
}
@implementation NSAppleEventManager {
    NSMutableDictionary *_handlers, *_pending;
    uintptr_t _sequence;
}
+ (NSAppleEventManager *)sharedAppleEventManager {
    static NSAppleEventManager *manager;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
      manager = [NSAppleEventManager new];
    });
    return manager;
}
- (instancetype)init {
    if ((self = [super init])) {
        _handlers = [NSMutableDictionary new];
        _pending = [NSMutableDictionary new];
    }
    return self;
}
- (void)setEventHandler:(id)handler
            andSelector:(SEL)selector
          forEventClass:(AEEventClass)c
             andEventID:(AEEventID)i {
    if (!handler || !selector || ![handler respondsToSelector:selector])
        mineRaise(NSInvalidArgumentException, @"Apple event handler requires a callable selector");
    MineAppleHandler *entry = [[[MineAppleHandler alloc] init] autorelease];
    entry.target = handler;
    entry.action = selector;
    @synchronized(self) {
        _handlers[handlerKey(c, i)] = entry;
    }
}
- (void)removeEventHandlerForEventClass:(AEEventClass)c andEventID:(AEEventID)i {
    @synchronized(self) {
        [_handlers removeObjectForKey:handlerKey(c, i)];
    }
}
- (MineAppleHandler *)mineHandler:(NSAppleEventDescriptor *)event {
    @synchronized(self) {
        id entry=_handlers[handlerKey(event.eventClass,event.eventID)]?:_handlers[handlerKey(event.eventClass,typeWildCard)]?:_handlers[handlerKey(typeWildCard,event.eventID)]?:_handlers[handlerKey(typeWildCard,typeWildCard)];
        return [[entry retain] autorelease];
    }
}
- (MineAppleDelivery *)mineCurrent {
    NSMutableArray *stack = eventStack();
    MineAppleDelivery *top;
    while ((top = stack.lastObject) && top->finished)
        [stack removeLastObject];
    return top;
}
- (NSAppleEventDescriptor *)currentAppleEvent {
    @synchronized(self) {
        MineAppleDelivery *frame = [self mineCurrent];
        return frame ? [[frame->request retain] autorelease] : nil;
    }
}
- (NSAppleEventDescriptor *)currentReplyAppleEvent {
    @synchronized(self) {
        MineAppleDelivery *frame = [self mineCurrent];
        return frame ? [[frame->reply retain] autorelease] : nil;
    }
}
- (NSAppleEventManagerSuspensionID)suspendCurrentAppleEvent {
    @synchronized(self) {
        MineAppleDelivery *frame = [self mineCurrent];
        if (!frame)
            return NULL;
        if (!frame->suspended) {
            do {
                _sequence++;
            } while (!_sequence || _pending[@(_sequence)]);
            frame->identifier = (NSAppleEventManagerSuspensionID)_sequence;
            _pending[@(_sequence)] = frame;
            frame->suspended = YES;
        }
        [eventStack() removeObjectIdenticalTo:frame];
        return frame->identifier;
    }
}
- (NSAppleEventDescriptor *)appleEventForSuspensionID:(NSAppleEventManagerSuspensionID)i {
    @synchronized(self) {
        MineAppleDelivery *frame = _pending[@((uintptr_t)i)];
        return frame ? [[frame->request retain] autorelease] : nil;
    }
}
- (NSAppleEventDescriptor *)replyAppleEventForSuspensionID:(NSAppleEventManagerSuspensionID)i {
    @synchronized(self) {
        MineAppleDelivery *frame = _pending[@((uintptr_t)i)];
        return frame ? [[frame->reply retain] autorelease] : nil;
    }
}
- (void)setCurrentAppleEventAndReplyEventWithSuspensionID:(NSAppleEventManagerSuspensionID)i {
    @synchronized(self) {
        MineAppleDelivery *frame = _pending[@((uintptr_t)i)];
        if (frame && [self mineCurrent] != frame)
            [eventStack() addObject:frame];
    }
}
- (void)mineFinish:(MineAppleDelivery *)frame {
    @synchronized(self) {
        if (frame->finished)
            return;
        frame->finished = YES;
        frame->suspended = NO;
        if (frame->identifier)
            [_pending removeObjectForKey:@((uintptr_t)frame->identifier)];
        [eventStack() removeObjectIdenticalTo:frame];
        dispatch_semaphore_signal(frame->completion);
        if (frame->queueReply) {
            NSAppleEventDescriptor *answer = frame->reply;
            [NSRunLoop.mainRunLoop performBlock:^{
              [answer sendEventWithOptions:NSAppleEventSendNoReply timeout:0 error:NULL];
            }];
        }
    }
}
- (void)resumeWithSuspensionID:(NSAppleEventManagerSuspensionID)i {
    @synchronized(self) {
        MineAppleDelivery *frame = [[_pending[@((uintptr_t)i)] retain] autorelease];
        if (frame)
            [self mineFinish:frame];
    }
}
- (void)mineCall:(MineAppleHandler *)entry delivery:(MineAppleDelivery *)frame {
    [eventStack() addObject:frame];
    @try {
        ((void (*)(id, SEL, id, id))objc_msgSend)(entry.target, entry.action, frame->request,
                                                  frame->reply);
    } @catch (id ex) {
        @synchronized(self) {
            frame->queueReply = NO;
            [self mineFinish:frame];
        }
        @throw;
    } @finally {
        [eventStack() removeObjectIdenticalTo:frame];
    } @
    synchronized(self) {
        if (!frame->suspended)
            [self mineFinish:frame];
    }
}
- (NSAppleEventDescriptor *)mineSend:(NSAppleEventDescriptor *)event
                             options:(NSAppleEventSendOptions)opts
                             timeout:(NSTimeInterval)seconds
                               error:(NSError **)error {
    if (event.descriptorType != typeAppleEvent)
        return sendError(error, -1707);
    if (!addressesThisProcess([event attributeDescriptorForKeyword:keyAddressAttr]))
        return sendError(error, -600);
    MineAppleHandler *entry = [self mineHandler:event];
    if (!entry)
        return sendError(error, -1708);
    NSUInteger mode = opts & 3;
    if (!mode)
        mode = NSAppleEventSendWaitForReply;
    MineAppleDelivery *frame = [[[MineAppleDelivery alloc] init] autorelease];
    frame->request = [event copy];
    frame->reply = [[NSAppleEventDescriptor alloc]
        initWithEventClass:kCoreEventClass
                   eventID:kAEAnswer
          targetDescriptor:NSAppleEventDescriptor.currentProcessDescriptor
                  returnID:event.returnID
             transactionID:event.transactionID];
    if (opts & NSAppleEventSendDontExecute)
        return frame->reply;
    if (mode != NSAppleEventSendWaitForReply) {
        frame->queueReply = mode == NSAppleEventSendQueueReply;
        [NSRunLoop.mainRunLoop performBlock:^{
          [self mineCall:entry delivery:frame];
        }];
        return nil;
    }
    NSTimeInterval timeout = seconds == -2 ? INFINITY : seconds > 0 ? seconds : 60;
    NSTimeInterval deadline = NSProcessInfo.processInfo.systemUptime + timeout;
    [self mineCall:entry delivery:frame];
    // A handler can resume on another thread or schedule its completion in the sender's run loop.
    for (;;) {
        @synchronized(self) {
            if (frame->finished)
                return [[frame->reply retain] autorelease];
            if (NSProcessInfo.processInfo.systemUptime >= deadline) {
                [self mineFinish:frame];
                return sendError(error, -1712);
            }
        }
        [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate date]];
        NSTimeInterval remaining = deadline - NSProcessInfo.processInfo.systemUptime;
        if (remaining > 0)
            dispatch_semaphore_wait(
                frame->completion,
                dispatch_time(DISPATCH_TIME_NOW, (int64_t)((remaining < .01 ? remaining : .01) * NSEC_PER_SEC)));
    }
}
- (void)dealloc {
    [_handlers release];
    [_pending release];
    [super dealloc];
}
@end
