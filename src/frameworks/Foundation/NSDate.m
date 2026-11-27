/* SPDX-License-Identifier: MIT */
#import "FoundationPrivate.h"
#import <Foundation/NSDate.h>
#import <Foundation/NSCalendarDate.h>
#include <time.h>

const NSTimeInterval NSTimeIntervalSince1970 = 978307200.0;
@implementation NSDate {
    NSTimeInterval _instant;
}
+ (NSTimeInterval)timeIntervalSinceReferenceDate {
    struct timespec now;
    if (clock_gettime(CLOCK_REALTIME, &now))
        mineRaise(NSInternalInconsistencyException, @"Cannot read the calendar clock");
    return (now.tv_sec - NSTimeIntervalSince1970) + now.tv_nsec * 1e-9;
}
+ (instancetype)date {
    return [[[self alloc] init] autorelease];
}
+ (instancetype)dateWithTimeIntervalSinceReferenceDate:(NSTimeInterval)seconds {
    return [[[self alloc] initWithTimeIntervalSinceReferenceDate:seconds] autorelease];
}
+ (instancetype)dateWithTimeIntervalSinceNow:(NSTimeInterval)seconds {
    return [self
        dateWithTimeIntervalSinceReferenceDate:[NSDate timeIntervalSinceReferenceDate] + seconds];
}
+ (instancetype)dateWithTimeIntervalSince1970:(NSTimeInterval)seconds {
    return [self dateWithTimeIntervalSinceReferenceDate:seconds - NSTimeIntervalSince1970];
}
+ (instancetype)dateWithTimeInterval:(NSTimeInterval)seconds sinceDate:(NSDate *)date {
    return
        [self dateWithTimeIntervalSinceReferenceDate:date.timeIntervalSinceReferenceDate + seconds];
}
+ (NSDate *)distantPast {
    return [self dateWithTimeIntervalSinceReferenceDate:-63114076800.0];
}
+ (NSDate *)distantFuture {
    return [self dateWithTimeIntervalSinceReferenceDate:63113904000.0];
}
- (instancetype)init {
    return [self initWithTimeIntervalSinceReferenceDate:[NSDate timeIntervalSinceReferenceDate]];
}
- (instancetype)initWithTimeIntervalSinceReferenceDate:(NSTimeInterval)seconds {
    if ((self = [super init]))
        _instant = seconds;
    return self;
}
- (instancetype)initWithTimeIntervalSinceNow:(NSTimeInterval)seconds {
    return [self
        initWithTimeIntervalSinceReferenceDate:[NSDate timeIntervalSinceReferenceDate] + seconds];
}
- (instancetype)initWithTimeIntervalSince1970:(NSTimeInterval)seconds {
    return [self initWithTimeIntervalSinceReferenceDate:seconds - NSTimeIntervalSince1970];
}
- (instancetype)initWithTimeInterval:(NSTimeInterval)seconds sinceDate:(NSDate *)date {
    return
        [self initWithTimeIntervalSinceReferenceDate:date.timeIntervalSinceReferenceDate + seconds];
}
- (NSTimeInterval)timeIntervalSinceReferenceDate {
    return _instant;
}
- (NSTimeInterval)timeIntervalSince1970 {
    return self.timeIntervalSinceReferenceDate + NSTimeIntervalSince1970;
}
- (NSTimeInterval)timeIntervalSinceNow {
    return self.timeIntervalSinceReferenceDate - [NSDate timeIntervalSinceReferenceDate];
}
- (NSTimeInterval)timeIntervalSinceDate:(NSDate *)date {
    return self.timeIntervalSinceReferenceDate - date.timeIntervalSinceReferenceDate;
}
- (NSDate *)dateByAddingTimeInterval:(NSTimeInterval)seconds {
    return [NSDate
        dateWithTimeIntervalSinceReferenceDate:self.timeIntervalSinceReferenceDate + seconds];
}
- (NSComparisonResult)compare:(NSDate *)date {
    NSTimeInterval a = self.timeIntervalSinceReferenceDate, b = date.timeIntervalSinceReferenceDate;
    return a < b ? NSOrderedAscending : a > b ? NSOrderedDescending : NSOrderedSame;
}
- (NSDate *)earlierDate:(NSDate *)date {
    return [self compare:date] == NSOrderedDescending ? date : self;
}
- (NSDate *)laterDate:(NSDate *)date {
    return [self compare:date] == NSOrderedAscending ? date : self;
}
- (BOOL)isEqualToDate:(NSDate *)date {
    return date && self.timeIntervalSinceReferenceDate == date.timeIntervalSinceReferenceDate;
}
- (NSCalendarDate *)dateWithCalendarFormat:(NSString *)format timeZone:(NSTimeZone *)zone {
    NSCalendarDate *date = [NSCalendarDate dateWithTimeIntervalSinceReferenceDate:self.timeIntervalSinceReferenceDate];
    date.calendarFormat = format;
    date.timeZone = zone;
    return date;
}
- (BOOL)isEqual:(id)o {
    return [o isKindOfClass:[NSDate class]] && [self isEqualToDate:o];
}
- (NSUInteger)hash {
    union {
        double d;
        NSUInteger bits;
    } u = {self.timeIntervalSinceReferenceDate};
    return u.d == 0 ? 0 : u.bits;
}
- (id)copyWithZone:(NSZone *)zone {
    return [self retain];
}
@end
