/* SPDX-License-Identifier: MIT -- actual run-loop deferred/idle delivery, modes and ownership. */
#include "cocoa_check.h"
#import <Foundation/Foundation.h>
#import <Foundation/NSNotificationQueue.h>
#include <CoreFoundation/CFRunLoop.h>
#include <pthread.h>
@interface Recorder:NSObject
@property(retain) NSMutableArray *events;
@property(assign) NSNotificationQueue *queue;
@property BOOL throwNext;
@end
@implementation Recorder
- (instancetype)init {if((self=[super init]))_events=[NSMutableArray new];return self;}
- (void)note:(NSNotification *)note {
    if(_throwNext){_throwNext=NO;[[NSException exceptionWithName:@"QueueObserver" reason:@"actual exception" userInfo:nil]raise];}
    [_events addObject:note.userInfo[@"tag"]?:note.name];
    if([note.name isEqual:@"cancelOther"]){[_queue dequeueNotificationsMatching:[NSNotification notificationWithName:@"removed" object:nil]coalesceMask:NSNotificationCoalescingOnName];[_queue enqueueNotification:[NSNotification notificationWithName:@"reentrant" object:nil]postingStyle:NSPostASAP];}
}
- (void)dealloc {[_events release];[super dealloc];}
@end
static NSNotification *note(NSString *name,id sender,NSString *tag) {return[NSNotification notificationWithName:name object:sender userInfo:tag?@{@"tag":tag}:nil];}
static void drain(NSRunLoop *loop,NSString *mode) {NSDate *limit=[NSDate dateWithTimeIntervalSinceNow:.003];while([loop runMode:mode beforeDate:limit])if(limit.timeIntervalSinceNow<=0)break;}
extern id objc_storeWeak(id *,id);extern id objc_loadWeakRetained(id *);extern void objc_destroyWeak(id *);
static BOOL alive(id *slot) {id value=objc_loadWeakRetained(slot);BOOL result=value!=nil;[value release];return result;}
static NSNotificationQueue *mainDefault;
static void *worker(void *unused) {(void)unused;@autoreleasepool{CHECK(NSNotificationQueue.defaultQueue!=mainDefault&&NSNotificationQueue.defaultQueue==NSNotificationQueue.defaultQueue);NSNotificationCenter *center=[NSNotificationCenter new];Recorder *record=[Recorder new];[center addObserver:record selector:@selector(note:)name:nil object:nil];NSNotificationQueue *queue=[[NSNotificationQueue alloc]initWithNotificationCenter:center];record.queue=queue;
    NSString *mode=@"WorkerIdleOnly";[queue enqueueNotification:note(@"idle",nil,nil)postingStyle:NSPostWhenIdle coalesceMask:0 forModes:@[mode]];CHECK(![NSRunLoop.currentRunLoop runMode:mode beforeDate:[NSDate dateWithTimeIntervalSinceNow:.003]]);CHECK(record.events.count==0);
    NSTimer *timer=[NSTimer timerWithTimeInterval:.2 repeats:NO block:^(NSTimer *timer){(void)timer;}];[NSRunLoop.currentRunLoop addTimer:timer forMode:mode];[NSRunLoop.currentRunLoop runMode:mode beforeDate:[NSDate dateWithTimeIntervalSinceNow:.003]];CHECK(record.events.count==1&&[record.events[0]isEqual:@"idle"]);[timer invalidate];[queue release];[center removeObserver:record];[record release];[center release];}return NULL;}
int main(void) {@autoreleasepool{
    NSNotificationCenter *center=[NSNotificationCenter new];Recorder *record=[Recorder new];[center addObserver:record selector:@selector(note:)name:nil object:nil];NSNotificationQueue *queue=[[NSNotificationQueue alloc]initWithNotificationCenter:center];record.queue=queue;NSRunLoop *loop=NSRunLoop.currentRunLoop;NSObject *one=[NSObject new],*two=[NSObject new];
    [queue enqueueNotification:note(@"now",one,nil)postingStyle:NSPostNow];CHECK(record.events.count==1);[record.events removeAllObjects];
    [queue enqueueNotification:note(@"same",one,@"first")postingStyle:NSPostASAP];[queue enqueueNotification:note(@"same",one,@"second")postingStyle:NSPostASAP];[queue enqueueNotification:note(@"same",two,@"other-sender")postingStyle:NSPostASAP];CHECK(!record.events.count);drain(loop,NSDefaultRunLoopMode);CHECK((record.events.count==2&&[record.events isEqual:@[@"first",@"other-sender"]]));[record.events removeAllObjects];
    [queue enqueueNotification:note(@"name",one,@"name-first")postingStyle:NSPostASAP coalesceMask:0 forModes:nil];[queue enqueueNotification:note(@"name",two,@"name-second")postingStyle:NSPostASAP coalesceMask:0 forModes:nil];[queue enqueueNotification:note(@"name",two,@"coalesced")postingStyle:NSPostASAP coalesceMask:NSNotificationCoalescingOnName forModes:nil];drain(loop,NSDefaultRunLoopMode);CHECK(record.events.count==1);[record.events removeAllObjects];
    [queue enqueueNotification:note(@"a",one,@"sender-first")postingStyle:NSPostASAP coalesceMask:0 forModes:nil];[queue enqueueNotification:note(@"b",one,@"sender-second")postingStyle:NSPostASAP coalesceMask:NSNotificationCoalescingOnSender forModes:nil];drain(loop,NSDefaultRunLoopMode);CHECK(record.events.count==1);[record.events removeAllObjects];
    [queue enqueueNotification:note(@"duplicates",one,nil)postingStyle:NSPostASAP coalesceMask:0 forModes:nil];[queue enqueueNotification:note(@"duplicates",one,nil)postingStyle:NSPostASAP coalesceMask:0 forModes:nil];drain(loop,NSDefaultRunLoopMode);CHECK(record.events.count==2);[record.events removeAllObjects];
    [queue enqueueNotification:note(@"immediate",one,@"pending")postingStyle:NSPostASAP];[queue enqueueNotification:note(@"immediate",one,@"immediate")postingStyle:NSPostNow];CHECK(record.events.count==1&&[record.events[0]isEqual:@"immediate"]);drain(loop,NSDefaultRunLoopMode);CHECK(record.events.count==1);[record.events removeAllObjects];
    NSString *custom=@"NotificationCustomMode";[queue enqueueNotification:note(@"custom",one,nil)postingStyle:NSPostASAP coalesceMask:0 forModes:@[custom]];drain(loop,NSDefaultRunLoopMode);CHECK(!record.events.count);drain(loop,custom);CHECK(record.events.count==1);[record.events removeAllObjects];
    CFRunLoopAddCommonMode(loop.getCFRunLoop,(CFStringRef)custom);[queue enqueueNotification:note(@"common",one,nil)postingStyle:NSPostASAP coalesceMask:0 forModes:@[NSRunLoopCommonModes]];drain(loop,custom);CHECK(record.events.count==1);[record.events removeAllObjects];
    [loop performBlock:^{[record.events addObject:@"begin"];[queue enqueueNotification:note(@"after-callout",nil,nil)postingStyle:NSPostASAP];[record.events addObject:@"end"];}];drain(loop,NSDefaultRunLoopMode);CHECK(([record.events isEqual:@[@"begin",@"end",@"after-callout"]]));[record.events removeAllObjects];
    NSTimer *timer=[NSTimer timerWithTimeInterval:.1 repeats:NO block:^(NSTimer *timer){(void)timer;}];[loop addTimer:timer forMode:custom];[queue enqueueNotification:note(@"idle",nil,nil)postingStyle:NSPostWhenIdle coalesceMask:0 forModes:@[custom]];[queue enqueueNotification:note(@"asap",nil,nil)postingStyle:NSPostASAP coalesceMask:0 forModes:@[custom]];drain(loop,custom);CHECK(([record.events isEqual:@[@"asap",@"idle"]]));[timer invalidate];[record.events removeAllObjects];
    [queue enqueueNotification:note(@"cancelOther",nil,nil)postingStyle:NSPostASAP];[queue enqueueNotification:note(@"removed",nil,nil)postingStyle:NSPostASAP];drain(loop,NSDefaultRunLoopMode);CHECK(([record.events isEqual:@[@"cancelOther",@"reentrant"]]));[record.events removeAllObjects];
    record.throwNext=YES;[queue enqueueNotification:note(@"throws",nil,nil)postingStyle:NSPostASAP];BOOL threw=NO;@try{drain(loop,NSDefaultRunLoopMode);}@catch(NSException *exception){threw=[exception.name isEqual:@"QueueObserver"];}CHECK(threw);[queue enqueueNotification:note(@"after-throw",nil,nil)postingStyle:NSPostASAP];drain(loop,NSDefaultRunLoopMode);CHECK(record.events.count==1&&[record.events[0]isEqual:@"after-throw"]);[record.events removeAllObjects];
    id weak=nil;@autoreleasepool{NSObject *sender=[NSObject new];objc_storeWeak(&weak,sender);NSNotification *notification=[[NSNotification alloc]initWithName:@"owned" object:sender userInfo:nil];[queue enqueueNotification:notification postingStyle:NSPostASAP coalesceMask:0 forModes:@[@"NeverRunMode"]];[notification release];[sender release];}CHECK(alive(&weak));@autoreleasepool{[queue dequeueNotificationsMatching:note(@"owned",nil,nil)coalesceMask:NSNotificationCoalescingOnName];}CHECK(!alive(&weak));objc_destroyWeak(&weak);
    @autoreleasepool{NSObject *sender=[NSObject new];objc_storeWeak(&weak,sender);NSNotificationQueue *temporary=[[NSNotificationQueue alloc]initWithNotificationCenter:center];[temporary enqueueNotification:note(@"dispose",sender,nil)postingStyle:NSPostASAP coalesceMask:0 forModes:@[@"NeverRunMode"]];[temporary release];[sender release];}CHECK(!alive(&weak));objc_destroyWeak(&weak);
    mainDefault=NSNotificationQueue.defaultQueue;CHECK(mainDefault==NSNotificationQueue.defaultQueue);pthread_t thread;CHECK(!pthread_create(&thread,NULL,worker,NULL));CHECK(!pthread_join(thread,NULL));
    [one release];[two release];[queue release];[center removeObserver:record];[record release];[center release];puts("notification-queue: ASAP/idle/now, FIFO/coalescing/modes, reentrant dequeue/throw, thread defaults and ownership passed");
}return 0;}
