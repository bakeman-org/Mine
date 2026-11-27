/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSCalendar.h>
#define NSDateComponentUndefined NSIntegerMax
@interface NSDateComponents : NSObject <NSCopying>
@property(copy) NSCalendar *calendar;
@property(copy) NSTimeZone *timeZone;
@property NSInteger era, year, month, day, hour, minute, second, nanosecond;
@property NSInteger weekday, weekdayOrdinal, quarter, weekOfMonth, weekOfYear, yearForWeekOfYear;
@property NSInteger week;
@property(getter=isLeapMonth) BOOL leapMonth;
@property(readonly, copy) NSDate *date;
@property(readonly, getter=isValidDate) BOOL validDate;
- (BOOL)isValidDateInCalendar:(NSCalendar *)calendar;
- (void)setValue:(NSInteger)value forComponent:(NSCalendarUnit)unit;
- (NSInteger)valueForComponent:(NSCalendarUnit)unit;
@end
