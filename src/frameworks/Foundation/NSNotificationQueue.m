/* SPDX-License-Identifier: MIT -- run-loop queued delivery over the shared scheduler.
 * ASAP entries are actual signalled input sources. Idle entries are observers,
 * never synthetic input keeping an otherwise-finished run loop alive.
 */
#import <Foundation/Foundation.h>
#import <Foundation/NSNotificationQueue.h>
#import "FoundationPrivate.h"
#import "MineRunLoop.h"
#include <CoreFoundation/CFRunLoop.h>
#include <pthread.h>
#include <limits.h>
@interface MineQueuedNotification : MineRunLoopParticipant {
@public
    __weak NSNotificationQueue *queue;
    NSNotification *notification;
    NSArray *modes;
    NSPostingStyle style;
}
@end
@interface NSNotificationQueue () {
    NSNotificationCenter *_center;
    NSRunLoop *_loop;
    NSMutableArray *_entries;
    pthread_t _owner;
    NSInteger _nextOrder;
}
- (void)minePostEntry:(MineQueuedNotification *)entry;
@end
@implementation MineQueuedNotification
- (void)performActivity:(NSUInteger)activity {
    (void)activity;NSNotificationQueue *owner=[queue retain];
    @try {if(owner)[owner minePostEntry:self];else[self invalidate];}
    @finally {[owner release];}
}
- (void)dealloc {[notification release];[modes release];[super dealloc];}
@end
static BOOL matchesNotification(NSNotification *a,NSNotification *b,NSUInteger mask) {
    return mask&&(!(mask&NSNotificationCoalescingOnName)||[a.name isEqual:b.name])&&(!(mask&NSNotificationCoalescingOnSender)||a.object==b.object);
}
static void validateMask(NSUInteger mask) {if(mask&~3UL)mineRaise(NSInvalidArgumentException,@"Invalid notification coalescing mask");}
@implementation NSNotificationQueue
+ (NSNotificationQueue *)defaultQueue {
    NSMutableDictionary *thread=NSThread.currentThread.threadDictionary;NSString *key=@"org.mine.Foundation.notificationQueue";NSNotificationQueue *queue=thread[key];
    if(!queue){queue=[[[self alloc]initWithNotificationCenter:NSNotificationCenter.defaultCenter]autorelease];thread[key]=queue;}return queue;
}
- (instancetype)init {return[self initWithNotificationCenter:NSNotificationCenter.defaultCenter];}
- (instancetype)initWithNotificationCenter:(NSNotificationCenter *)center {
    if(![center isKindOfClass:NSNotificationCenter.class]){[self release];mineRaise(NSInvalidArgumentException,@"A notification queue requires a notification center");}
    if((self=[super init])){_center=[center retain];_loop=[NSRunLoop.currentRunLoop retain];_entries=[NSMutableArray new];_owner=pthread_self();}return self;
}
- (void)mineCheckThread {if(!pthread_equal(_owner,pthread_self()))mineRaise(NSInvalidArgumentException,@"Use a notification queue on its owning thread");}
- (void)mineRemoveEntry:(MineQueuedNotification *)entry {
    [entry retain];
    @try {[_entries removeObjectIdenticalTo:entry];[entry invalidate];}
    @finally {[entry release];}
}
- (void)minePostEntry:(MineQueuedNotification *)entry {
    [self mineCheckThread];
    if(![_entries containsObject:entry])return;
    [entry retain];
    @try {[self mineRemoveEntry:entry];[_center postNotification:entry->notification];}
    @finally {[entry release];}
}
- (void)enqueueNotification:(NSNotification *)notification postingStyle:(NSPostingStyle)style {
    [self enqueueNotification:notification postingStyle:style coalesceMask:NSNotificationCoalescingOnName|NSNotificationCoalescingOnSender forModes:nil];
}
- (void)enqueueNotification:(NSNotification *)notification postingStyle:(NSPostingStyle)style coalesceMask:(NSUInteger)mask forModes:(NSArray *)requestedModes {
    [self mineCheckThread];validateMask(mask);
    if(![notification isKindOfClass:NSNotification.class]||style<NSPostWhenIdle||style>NSPostNow)mineRaise(NSInvalidArgumentException,@"Invalid queued notification or posting style");
    if(requestedModes&&![requestedModes isKindOfClass:NSArray.class])mineRaise(NSInvalidArgumentException,@"Notification modes must be an array");
    NSMutableArray *modes=[NSMutableArray array];
    for(id mode in requestedModes?:@[NSDefaultRunLoopMode]) {
        if(![mode isKindOfClass:NSString.class]||![mode length])mineRaise(NSInvalidArgumentException,@"A notification run-loop mode must be a nonempty string");
        NSString *copy=[[mode copy]autorelease];if(![modes containsObject:copy])[modes addObject:copy];
    }
    if(style==NSPostNow) {
        [self dequeueNotificationsMatching:notification coalesceMask:mask];
        [_center postNotification:notification];return;
    }
    MineQueuedNotification *first=nil;
    for(MineQueuedNotification *entry in [[_entries copy]autorelease])if(matchesNotification(entry->notification,notification,mask)) {
        if(!first)first=entry;else[self mineRemoveEntry:entry];
    }
    if(first)return;
    MineQueuedNotification *entry=[MineQueuedNotification new];entry->queue=self;entry->notification=[notification retain];entry->modes=[modes copy];entry->style=style;
    if(_nextOrder==LONG_MAX){if(_entries.count){[entry release];mineRaise(NSInternalInconsistencyException,@"Notification queue ordering capacity exceeded");}_nextOrder=0;}
    entry->order=_nextOrder++;entry->observer=style==NSPostWhenIdle;entry->activities=kCFRunLoopBeforeWaiting;
    @try {
        [_entries addObject:entry];
        for(NSString *mode in entry->modes)[_loop mineRegister:entry mode:mode];
        if(style==NSPostASAP)[entry signalSource];
        [_loop mineWake];
    } @catch(id exception){[self mineRemoveEntry:entry];@throw exception;}
    @finally {[entry release];}
}
- (void)dequeueNotificationsMatching:(NSNotification *)notification coalesceMask:(NSUInteger)mask {
    [self mineCheckThread];validateMask(mask);
    if(![notification isKindOfClass:NSNotification.class])mineRaise(NSInvalidArgumentException,@"A matching notification is required");
    for(MineQueuedNotification *entry in [[_entries copy]autorelease])if(matchesNotification(entry->notification,notification,mask))[self mineRemoveEntry:entry];
}
- (void)dealloc {
    for(MineQueuedNotification *entry in _entries){entry->queue=nil;[entry invalidate];}
    [_entries release];[_center release];[_loop release];[super dealloc];
}
@end
