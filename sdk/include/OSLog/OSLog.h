/* SPDX-License-Identifier: MIT -- OSLog framework public interface. */
#pragma once
#import <Foundation/Foundation.h>
#include <os/log.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSErrorDomain const OSLogErrorDomain;

typedef NS_OPTIONS(NSUInteger, OSLogEnumeratorOptions) {
    OSLogEnumeratorReverse = 0x01,
} NS_SWIFT_NAME(OSLogEnumerator.Options);

typedef NS_ENUM(NSInteger, OSLogEntryLogLevel) {
    OSLogEntryLogLevelUndefined = 0,
    OSLogEntryLogLevelDebug = 1,
    OSLogEntryLogLevelInfo = 2,
    OSLogEntryLogLevelNotice = 3,
    OSLogEntryLogLevelError = 4,
    OSLogEntryLogLevelFault = 5,
} NS_SWIFT_NAME(OSLogEntryLog.Level);

typedef NS_ENUM(NSInteger, OSLogEntryStoreCategory) {
    OSLogEntryStoreCategoryUndefined = 0,
    OSLogEntryStoreCategoryMetadata = 1,
    OSLogEntryStoreCategoryShortTerm = 2,
    OSLogEntryStoreCategoryLongTermAuto = 3,
    OSLogEntryStoreCategoryLongTerm1 = 4,
    OSLogEntryStoreCategoryLongTerm3 = 5,
    OSLogEntryStoreCategoryLongTerm7 = 6,
    OSLogEntryStoreCategoryLongTerm14 = 7,
    OSLogEntryStoreCategoryLongTerm30 = 8,
} NS_SWIFT_NAME(OSLogEntry.StoreCategory);

typedef NS_ENUM(NSInteger, OSLogStoreScope) {
    OSLogStoreSystem NS_SWIFT_NAME(system) = 0,
    OSLogStoreCurrentProcessIdentifier NS_SWIFT_NAME(currentProcessIdentifier) = 1,
} NS_SWIFT_NAME(OSLogStore.Scope);

typedef uint64_t os_activity_id_t;
typedef uint64_t os_signpost_id_t;

@interface OSLogPosition : NSObject
@end

@interface OSLogEntry : NSObject
@property(readonly, copy) NSString *composedMessage;
@property(readonly, strong) NSDate *date;
@property(readonly) OSLogEntryStoreCategory storeCategory;
@end

@interface OSLogEntryLog : OSLogEntry
@property(readonly) os_activity_id_t activityIdentifier;
@property(readonly, copy) NSString *process;
@property(readonly) pid_t processIdentifier;
@property(readonly, copy) NSString *sender;
@property(readonly) uint64_t threadIdentifier;
@property(readonly, copy) NSString *category;
@property(readonly, copy) NSString *subsystem;
@property(readonly) OSLogEntryLogLevel level;
@end

@interface OSLogEnumerator : NSEnumerator
@end

@interface OSLogStore : NSObject
+ (nullable instancetype)localStoreAndReturnError:(NSError **)error NS_SWIFT_NAME(local());
+ (nullable instancetype)storeWithScope:(OSLogStoreScope)scope error:(NSError **)error
    NS_SWIFT_NAME(init(scope:));
+ (nullable instancetype)storeWithURL:(NSURL *)url error:(NSError **)error NS_SWIFT_NAME(init(url:));
- (nullable OSLogEnumerator *)entriesEnumeratorWithOptions:(OSLogEnumeratorOptions)options
                                                  position:(nullable OSLogPosition *)position
                                                 predicate:(nullable NSPredicate *)predicate
                                                     error:(NSError **)error
    NS_SWIFT_NAME(_entries(with:at:matching:));
- (nullable OSLogEnumerator *)entriesEnumeratorAndReturnError:(NSError **)error;
- (OSLogPosition *)positionWithDate:(NSDate *)date NS_SWIFT_NAME(position(date:));
- (OSLogPosition *)positionWithTimeIntervalSinceEnd:(NSTimeInterval)seconds
    NS_SWIFT_NAME(position(timeIntervalSinceEnd:));
- (OSLogPosition *)positionWithTimeIntervalSinceLatestBoot:(NSTimeInterval)seconds
    NS_SWIFT_NAME(position(timeIntervalSinceLatestBoot:));
@end

NS_ASSUME_NONNULL_END
