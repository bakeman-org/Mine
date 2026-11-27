/* SPDX-License-Identifier: MIT */
#import <Foundation/Foundation.h>
#include <dispatch/dispatch.h>
#include <mine/notification_abi.h>
#include <mine/window_abi.h>
#include <objc/message.h>
#include <dlfcn.h>
#include <math.h>
#include <time.h>

NSString *const NSUserNotificationDefaultSoundName = @"NSUserNotificationDefaultSoundName";

@interface NSUserNotification ()
@property (atomic, copy, readwrite) NSDate *actualDeliveryDate;
@property (atomic, readwrite, getter=isPresented) BOOL presented;
@property (atomic, readwrite) NSUserNotificationActivationType activationType;
@property (atomic, copy) NSString *mineToken;
@end

@implementation NSUserNotification
- (instancetype)init {
    if ((self = [super init])) {
        _mineToken = [[NSUUID UUID].UUIDString copy];
        _hasActionButton = YES;
    }
    return self;
}
- (BOOL)isRemote { return NO; }
- (id)copyWithZone:(NSZone *)zone {
    @synchronized(self) {
        NSUserNotification *copy = [[[self class] allocWithZone:zone] init];
        copy.title=self.title; copy.subtitle=self.subtitle; copy.informativeText=self.informativeText;
        copy.identifier=self.identifier; copy.soundName=self.soundName; copy.userInfo=self.userInfo;
        copy.deliveryDate=self.deliveryDate; copy.deliveryRepeatInterval=self.deliveryRepeatInterval;
        copy.deliveryTimeZone=self.deliveryTimeZone; copy.hasActionButton=self.hasActionButton;
        copy.actionButtonTitle=self.actionButtonTitle; copy.actualDeliveryDate=self.actualDeliveryDate;
        copy.presented=self.presented; copy.activationType=self.activationType; copy.mineToken=self.mineToken;
        return copy;
    }
}
- (void)dealloc {
    [_title release]; [_subtitle release]; [_informativeText release]; [_soundName release];
    [_identifier release]; [_userInfo release]; [_deliveryDate release]; [_deliveryRepeatInterval release];
    [_deliveryTimeZone release]; [_actionButtonTitle release]; [_actualDeliveryDate release]; [_mineToken release];
    [super dealloc];
}
@end

@interface MineLegacyDeliveredNotification : NSObject
@property (retain) NSUserNotification *notification;
@property uint32_t daemonIdentifier;
@property (copy) NSString *activationToken;
@end
@implementation MineLegacyDeliveredNotification
- (void)dealloc { [_notification release]; [_activationToken release]; [super dealloc]; }
@end

static char notificationQueueKey;
static BOOL sameNotification(NSUserNotification *a, NSUserNotification *b) {
    return a==b || [a.mineToken isEqual:b.mineToken] ||
        (a.identifier.length && [a.identifier isEqual:b.identifier]);
}
static id currentApplication(void) {
    id *slot=(id *)dlsym(RTLD_DEFAULT,"NSApp");
    return slot ? *slot : nil;
}
static BOOL applicationIsActive(void) {
    id app=currentApplication();
    return app && ((BOOL (*)(id,SEL))objc_msgSend)(app,@selector(isActive));
}
static NSDate *repeatDate(NSUserNotification *notification, NSDate *date) {
    NSDateComponents *components=notification.deliveryRepeatInterval;
    if (!components) return nil;
    NSCalendar *calendar=[[(components.calendar ?: NSCalendar.currentCalendar) copy] autorelease];
    if (components.timeZone ?: notification.deliveryTimeZone)
        calendar.timeZone=components.timeZone ?: notification.deliveryTimeZone;
    const NSCalendarUnit units[]={NSCalendarUnitEra,NSCalendarUnitYear,NSCalendarUnitYearForWeekOfYear,
        NSCalendarUnitQuarter,NSCalendarUnitMonth,NSCalendarUnitWeekOfYear,NSCalendarUnitWeekOfMonth,
        NSCalendarUnitDay,NSCalendarUnitWeekday,NSCalendarUnitWeekdayOrdinal,NSCalendarUnitHour,
        NSCalendarUnitMinute,NSCalendarUnitSecond,NSCalendarUnitNanosecond};
    for (unsigned i=0;i<sizeof(units)/sizeof(*units);++i) {
        NSInteger value=[components valueForComponent:units[i]];
        if (value!=NSDateComponentUndefined && value)
            date=[calendar dateByAddingUnit:units[i] value:value toDate:date options:0];
        if (!date) return nil;
    }
    return date;
}

@implementation NSUserNotificationCenter {
    dispatch_queue_t _queue;
    dispatch_source_t _events, _timer;
    void *_transport;
    uint32_t _capabilities;
    NSMutableArray *_scheduled, *_delivered;
}
+ (NSUserNotificationCenter *)defaultUserNotificationCenter {
    static NSUserNotificationCenter *center;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ center=[self new]; });
    return center;
}
- (instancetype)init {
    if ((self=[super init])) {
        _queue=dispatch_queue_create("mine.legacy-user-notifications",DISPATCH_QUEUE_SERIAL);
        dispatch_queue_set_specific(_queue,&notificationQueueKey,self,NULL);
        _scheduled=[NSMutableArray new]; _delivered=[NSMutableArray new];
    }
    return self;
}
- (void)minePerform:(dispatch_block_t)block {
    if (dispatch_get_specific(&notificationQueueKey)==self) block();
    else dispatch_sync(_queue,block);
}
- (void)mineCloseTransport {
    if (_events) {
        dispatch_source_cancel(_events);
        dispatch_release(_events);
        _events=NULL;
    }
    _transport=NULL; _capabilities=0;
    // Host IDs cannot outlive the connection that owns them.
    for (MineLegacyDeliveredNotification *record in [[_delivered copy] autorelease])
        if (record.daemonIdentifier) [_delivered removeObjectIdenticalTo:record];
}
- (int32_t)mineOpenTransport {
    if (_transport) return MINE_NOTIFY_OK;
    int32_t fd=-1;
    int32_t status=mine_host_notification_open(&_transport,&_capabilities,&fd);
    if (status!=MINE_NOTIFY_OK) return status;
    _events=dispatch_source_create(DISPATCH_SOURCE_TYPE_READ,fd,0,_queue);
    if (!_events) {
        mine_host_notification_close(_transport); _transport=NULL; _capabilities=0;
        return MINE_NOTIFY_FAILED;
    }
    void *transport=_transport;
    __weak NSUserNotificationCenter *owner=self;
    dispatch_source_set_event_handler(_events,^{ @autoreleasepool { [owner mineReceiveEvents]; } });
    dispatch_source_set_cancel_handler(_events,^{ mine_host_notification_close(transport); });
    dispatch_resume(_events);
    return MINE_NOTIFY_OK;
}
- (MineLegacyDeliveredNotification *)mineDelivered:(NSUserNotification *)notification {
    for (MineLegacyDeliveredNotification *record in _delivered)
        if (sameNotification(record.notification,notification)) return record;
    return nil;
}
- (void)mineDidDeliver:(NSUserNotification *)notification {
    NSUserNotification *snapshot=[notification copy];
    dispatch_async(dispatch_get_main_queue(),^{ @autoreleasepool {
        id<NSUserNotificationCenterDelegate> delegate=self.delegate;
        if ([delegate respondsToSelector:@selector(userNotificationCenter:didDeliverNotification:)])
            [delegate userNotificationCenter:self didDeliverNotification:snapshot];
        [[NSNotificationCenter defaultCenter] postNotificationName:@"NSUserNotificationCenterDidDeliverNotification" object:snapshot];
    } });
    [snapshot release];
}
- (BOOL)mineDeliver:(NSUserNotification *)notification manual:(BOOL)manual {
    BOOL present=manual || !applicationIsActive();
    if (!present) {
        id<NSUserNotificationCenterDelegate> delegate=self.delegate;
        if ([delegate respondsToSelector:@selector(userNotificationCenter:shouldPresentNotification:)])
            present=[delegate userNotificationCenter:self shouldPresentNotification:notification];
    }
    MineLegacyDeliveredNotification *previous=[self mineDelivered:notification];
    uint32_t identifier=0;
    if (present) {
        int32_t status=[self mineOpenTransport];
        if (status!=MINE_NOTIFY_OK) return NO;
        const char *actions[4]={"default","Open","action","Open"};
        size_t count=0;
        if (_capabilities&MINE_NOTIFY_ACTIONS) {
            count=2;
            if (notification.hasActionButton) {
                count=4;
                actions[3]=notification.actionButtonTitle.UTF8String ?: "Open";
            }
        }
        NSString *app=[NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleDisplayName"] ?:
            [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleName"] ?: NSProcessInfo.processInfo.processName;
        NSString *body=notification.subtitle.length && notification.informativeText.length ?
            [NSString stringWithFormat:@"%@\n%@",notification.subtitle,notification.informativeText] :
            (notification.subtitle.length ? notification.subtitle : notification.informativeText) ?: @"";
        NSString *sound=nil;
        if (notification.soundName.length && ![notification.soundName isEqual:NSUserNotificationDefaultSoundName])
            sound=[NSBundle.mainBundle pathForResource:notification.soundName ofType:nil];
        mine_notification_media media={NULL,sound.fileSystemRepresentation};
        status=mine_host_notification_send_media(_transport,app.UTF8String,previous.daemonIdentifier,
            (notification.title ?: @"").UTF8String,body.UTF8String,actions,count,!notification.soundName.length,&identifier,&media);
        if (status!=MINE_NOTIFY_OK) {
            if (status==MINE_NOTIFY_UNAVAILABLE) [self mineCloseTransport];
            return NO;
        }
    } else if (previous.daemonIdentifier) {
        int32_t status=mine_host_notification_remove(_transport,previous.daemonIdentifier);
        if (status!=MINE_NOTIFY_OK) {
            if (status==MINE_NOTIFY_UNAVAILABLE) [self mineCloseTransport];
            return NO;
        }
    }
    if (previous) [_delivered removeObjectIdenticalTo:previous];
    notification.actualDeliveryDate=manual ? notification.deliveryDate ?: NSDate.date : NSDate.date;
    notification.presented=present;
    notification.activationType=NSUserNotificationActivationTypeNone;
    MineLegacyDeliveredNotification *record=[MineLegacyDeliveredNotification new];
    record.notification=[[notification copy] autorelease]; record.daemonIdentifier=identifier;
    [_delivered addObject:record]; [record release];
    [self mineDidDeliver:notification];
    return YES;
}
- (void)deliverNotification:(NSUserNotification *)notification {
    if (![notification isKindOfClass:NSUserNotification.class]) return;
    [self minePerform:^{
        if ([self mineDeliver:notification manual:YES]) {
            for (NSUserNotification *item in [[self->_scheduled copy] autorelease])
                if (sameNotification(item,notification)) [self->_scheduled removeObjectIdenticalTo:item];
            [self mineArmTimer];
        }
    }];
}
- (void)mineReceiveEvents {
    if (!_transport) return;
    mine_notification_event event;
    while (mine_host_notification_next(_transport,&event)>0) {
        MineLegacyDeliveredNotification *record=nil;
        for (MineLegacyDeliveredNotification *item in _delivered)
            if (item.daemonIdentifier==event.identifier) { record=item; break; }
        if (!record) continue;
        if (event.kind==MINE_NOTIFY_ACTIVATION) record.activationToken=[NSString stringWithUTF8String:event.text];
        else if (event.kind==MINE_NOTIFY_CLOSED) [_delivered removeObjectIdenticalTo:record];
        else if (event.kind==MINE_NOTIFY_ACTION) {
            NSUserNotificationActivationType type;
            if (!strcmp(event.text,"default")) type=NSUserNotificationActivationTypeContentsClicked;
            else if (!strcmp(event.text,"action") && record.notification.hasActionButton) type=NSUserNotificationActivationTypeActionButtonClicked;
            else continue;
            record.notification.activationType=type;
            NSUserNotification *notification=[record.notification copy];
            NSString *token=[record.activationToken copy]; record.activationToken=nil;
            dispatch_async(dispatch_get_main_queue(),^{ @autoreleasepool {
                id app=currentApplication();
                if (app) {
                    mine_window_set_activation_token(token.UTF8String);
                    @try { ((void (*)(id,SEL,BOOL))objc_msgSend)(app,@selector(activateIgnoringOtherApps:),YES); }
                    @finally { mine_window_set_activation_token(NULL); }
                }
                id<NSUserNotificationCenterDelegate> delegate=self.delegate;
                if ([delegate respondsToSelector:@selector(userNotificationCenter:didActivateNotification:)])
                    [delegate userNotificationCenter:self didActivateNotification:notification];
            } });
            [notification release]; [token release];
        }
    }
}
- (void)mineArmTimer {
    NSDate *next=nil;
    for (NSUserNotification *item in _scheduled)
        if (!next || [item.deliveryDate compare:next]==NSOrderedAscending) next=item.deliveryDate;
    if (!next) {
        if (_timer) { dispatch_source_cancel(_timer); dispatch_release(_timer); _timer=NULL; }
        return;
    }
    if (!_timer) {
        _timer=dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER,0,0,_queue);
        if (!_timer) return;
        __weak NSUserNotificationCenter *owner=self;
        dispatch_source_set_event_handler(_timer,^{ @autoreleasepool { [owner mineFireScheduled]; } });
        dispatch_resume(_timer);
    }
    NSTimeInterval seconds=next.timeIntervalSince1970;
    struct timespec when={(time_t)floor(seconds),(long)((seconds-floor(seconds))*1e9)};
    dispatch_source_set_timer(_timer,dispatch_walltime(&when,0),DISPATCH_TIME_FOREVER,1000000);
}
- (void)mineFireScheduled {
    NSDate *now=NSDate.date;
    for (NSUserNotification *notification in [[_scheduled copy] autorelease]) {
        if ([notification.deliveryDate compare:now]==NSOrderedDescending) continue;
        NSDate *next=repeatDate(notification,now);
        BOOL repeats=next && [next compare:now]==NSOrderedDescending;
        NSTimeInterval lateness=[now timeIntervalSinceDate:notification.deliveryDate];
        NSTimeInterval expiry=repeats && [next timeIntervalSinceDate:now]<900 ? 60 : 900;
        NSUserNotification *delivery=[[notification copy] autorelease];
        BOOL delivered=lateness<expiry && [self mineDeliver:delivery manual:NO];
        if (repeats) notification.deliveryDate=delivered ? repeatDate(notification,delivery.actualDeliveryDate) : next;
        else [_scheduled removeObjectIdenticalTo:notification];
    }
    [self mineArmTimer];
}
- (void)mineSchedule:(NSUserNotification *)notification {
    NSUserNotification *copy=[[notification copy] autorelease];
    copy.actualDeliveryDate=nil; copy.presented=NO; copy.activationType=NSUserNotificationActivationTypeNone;
    if (!copy.deliveryDate) copy.deliveryDate=NSDate.date;
    for (NSUserNotification *old in [[_scheduled copy] autorelease])
        if (sameNotification(old,copy)) [_scheduled removeObjectIdenticalTo:old];
    [_scheduled addObject:copy];
}
- (void)scheduleNotification:(NSUserNotification *)notification {
    if (![notification isKindOfClass:NSUserNotification.class]) return;
    [self minePerform:^{ [self mineSchedule:notification]; [self mineArmTimer]; }];
}
- (void)removeScheduledNotification:(NSUserNotification *)notification {
    if (![notification isKindOfClass:NSUserNotification.class]) return;
    [self minePerform:^{
        for (NSUserNotification *item in [[self->_scheduled copy] autorelease])
            if (sameNotification(item,notification)) [self->_scheduled removeObjectIdenticalTo:item];
        [self mineArmTimer];
    }];
}
- (NSArray *)scheduledNotifications {
    __block NSArray *items;
    [self minePerform:^{ items=[[NSArray alloc] initWithArray:self->_scheduled copyItems:YES]; }];
    return [items autorelease];
}
- (void)setScheduledNotifications:(NSArray *)notifications {
    NSArray *snapshot=[notifications copy];
    [self minePerform:^{
        [self->_scheduled removeAllObjects];
        for (NSUserNotification *item in snapshot)
            if ([item isKindOfClass:NSUserNotification.class]) [self mineSchedule:item];
        [self mineArmTimer];
    }];
    [snapshot release];
}
- (NSArray *)deliveredNotifications {
    __block NSArray *items;
    [self minePerform:^{
        [self mineReceiveEvents];
        NSMutableArray *notifications=[NSMutableArray array];
        for (MineLegacyDeliveredNotification *record in self->_delivered)
            [notifications addObject:[[record.notification copy] autorelease]];
        items=[notifications copy];
    }];
    return [items autorelease];
}
- (void)mineRemoveDelivered:(NSUserNotification *)notification {
    MineLegacyDeliveredNotification *record=[self mineDelivered:notification];
    if (!record) return;
    int32_t status=record.daemonIdentifier ? mine_host_notification_remove(_transport,record.daemonIdentifier) : MINE_NOTIFY_OK;
    if (status==MINE_NOTIFY_OK) [_delivered removeObjectIdenticalTo:record];
    else if (status==MINE_NOTIFY_UNAVAILABLE) [self mineCloseTransport];
}
- (void)removeDeliveredNotification:(NSUserNotification *)notification {
    if (![notification isKindOfClass:NSUserNotification.class]) return;
    [self minePerform:^{ [self mineReceiveEvents]; [self mineRemoveDelivered:notification]; }];
}
- (void)removeAllDeliveredNotifications {
    [self minePerform:^{
        [self mineReceiveEvents];
        for (MineLegacyDeliveredNotification *record in [[self->_delivered copy] autorelease])
            [self mineRemoveDelivered:record.notification];
    }];
}
- (void)dealloc {
    if (_timer) { dispatch_source_cancel(_timer); dispatch_release(_timer); }
    [self mineCloseTransport];
    [_scheduled release]; [_delivered release]; dispatch_release(_queue);
    [super dealloc];
}
@end
