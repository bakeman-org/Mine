/* SPDX-License-Identifier: MIT -- EventKit public interface. */
#pragma once
#import <Foundation/Foundation.h>

FOUNDATION_EXPORT NSErrorDomain const EKErrorDomain;
FOUNDATION_EXPORT NSNotificationName const EKEventStoreChangedNotification;

typedef NS_ENUM(NSUInteger, EKEntityType) { EKEntityTypeEvent = 0, EKEntityTypeReminder = 1 };
typedef NS_OPTIONS(NSUInteger, EKEntityMask) { EKEntityMaskEvent = 1 << 0, EKEntityMaskReminder = 1 << 1 };
typedef NS_ENUM(NSInteger, EKAuthorizationStatus) {
    EKAuthorizationStatusNotDetermined = 0, EKAuthorizationStatusRestricted = 1,
    EKAuthorizationStatusDenied = 2, EKAuthorizationStatusFullAccess = 3,
    EKAuthorizationStatusAuthorized = 3, EKAuthorizationStatusWriteOnly = 4,
};
typedef NS_ENUM(NSInteger, EKSpan) { EKSpanThisEvent = 0, EKSpanFutureEvents = 1 };

@interface EKObject : NSObject
@property(nonatomic, readonly) BOOL hasChanges;
- (BOOL)isNew;
- (void)reset;
- (void)rollback;
- (BOOL)refresh;
@end

@interface EKSource : EKObject
@property(nonatomic, readonly) NSString *sourceIdentifier;
@property(nonatomic, readonly) NSString *title;
@end

@interface EKCalendar : EKObject
@property(nonatomic, readonly) NSString *calendarIdentifier;
@property(nonatomic, copy) NSString *title;
@property(nonatomic, readonly) BOOL allowsContentModifications;
@property(nonatomic, retain) EKSource *source;
+ (EKCalendar *)calendarForEntityType:(EKEntityType)entityType eventStore:(id)eventStore;
@end

@interface EKCalendarItem : EKObject
@property(nonatomic, readonly) NSString *calendarItemIdentifier;
@property(nonatomic, retain) EKCalendar *calendar;
@property(nonatomic, copy) NSString *title;
@property(nonatomic, copy) NSString *location;
@property(nonatomic, copy) NSString *notes;
@property(nonatomic, copy) NSURL *URL;
@end

@interface EKEvent : EKCalendarItem
@property(nonatomic, readonly) NSString *eventIdentifier;
@property(nonatomic, getter=isAllDay) BOOL allDay;
@property(nonatomic, copy) NSDate *startDate;
@property(nonatomic, copy) NSDate *endDate;
+ (EKEvent *)eventWithEventStore:(id)eventStore;
@end

@interface EKReminder : EKCalendarItem
@property(nonatomic, copy) NSDateComponents *startDateComponents;
@property(nonatomic, copy) NSDateComponents *dueDateComponents;
@property(nonatomic, getter=isCompleted) BOOL completed;
@property(nonatomic, copy) NSDate *completionDate;
@property(nonatomic) NSUInteger priority;
+ (EKReminder *)reminderWithEventStore:(id)eventStore;
@end

@interface EKEventStore : NSObject
+ (EKAuthorizationStatus)authorizationStatusForEntityType:(EKEntityType)entityType;
- (void)requestAccessToEntityType:(EKEntityType)entityType completion:(void (^)(BOOL granted, NSError *error))completion;
- (void)requestFullAccessToEventsWithCompletion:(void (^)(BOOL granted, NSError *error))completion;
- (void)requestFullAccessToRemindersWithCompletion:(void (^)(BOOL granted, NSError *error))completion;
@property(nonatomic, readonly) NSArray<EKSource *> *sources;
@property(nonatomic, readonly) EKCalendar *defaultCalendarForNewEvents;
- (EKCalendar *)defaultCalendarForNewReminders;
- (NSArray<EKCalendar *> *)calendarsForEntityType:(EKEntityType)entityType;
- (EKCalendar *)calendarWithIdentifier:(NSString *)identifier;
- (BOOL)saveCalendar:(EKCalendar *)calendar commit:(BOOL)commit error:(NSError **)error;
- (BOOL)removeCalendar:(EKCalendar *)calendar commit:(BOOL)commit error:(NSError **)error;
- (EKEvent *)eventWithIdentifier:(NSString *)identifier;
- (EKCalendarItem *)calendarItemWithIdentifier:(NSString *)identifier;
- (BOOL)saveEvent:(EKEvent *)event span:(EKSpan)span error:(NSError **)error;
- (BOOL)saveEvent:(EKEvent *)event span:(EKSpan)span commit:(BOOL)commit error:(NSError **)error;
- (BOOL)removeEvent:(EKEvent *)event span:(EKSpan)span error:(NSError **)error;
- (BOOL)removeEvent:(EKEvent *)event span:(EKSpan)span commit:(BOOL)commit error:(NSError **)error;
- (NSPredicate *)predicateForEventsWithStartDate:(NSDate *)startDate endDate:(NSDate *)endDate calendars:(NSArray<EKCalendar *> *)calendars;
- (NSArray<EKEvent *> *)eventsMatchingPredicate:(NSPredicate *)predicate;
- (void)enumerateEventsMatchingPredicate:(NSPredicate *)predicate usingBlock:(void (^)(EKEvent *event, BOOL *stop))block;
- (BOOL)saveReminder:(EKReminder *)reminder commit:(BOOL)commit error:(NSError **)error;
- (BOOL)removeReminder:(EKReminder *)reminder commit:(BOOL)commit error:(NSError **)error;
- (BOOL)commit:(NSError **)error;
- (void)reset;
@end
