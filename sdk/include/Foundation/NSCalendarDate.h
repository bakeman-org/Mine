/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSDate.h>
#import <Foundation/NSCoder.h>
@class NSTimeZone;

@interface NSCalendarDate : NSDate <NSSecureCoding>
@property(nonatomic, copy) NSString *calendarFormat;
@property(nonatomic, copy) NSTimeZone *timeZone;
@property(readonly) NSInteger dayOfCommonEra, dayOfMonth, dayOfWeek, dayOfYear;
@property(readonly) NSInteger hourOfDay, minuteOfHour, monthOfYear, secondOfMinute, yearOfCommonEra;
+ (instancetype)calendarDate;
+ (instancetype)dateWithYear:(NSInteger)year month:(NSUInteger)month day:(NSUInteger)day
    hour:(NSUInteger)hour minute:(NSUInteger)minute second:(NSUInteger)second timeZone:(NSTimeZone *)timeZone;
+ (instancetype)dateWithString:(NSString *)description calendarFormat:(NSString *)format;
+ (instancetype)dateWithString:(NSString *)description calendarFormat:(NSString *)format locale:(id)locale;
- (instancetype)initWithYear:(NSInteger)year month:(NSUInteger)month day:(NSUInteger)day
    hour:(NSUInteger)hour minute:(NSUInteger)minute second:(NSUInteger)second timeZone:(NSTimeZone *)timeZone;
- (instancetype)initWithString:(NSString *)description;
- (instancetype)initWithString:(NSString *)description calendarFormat:(NSString *)format;
- (instancetype)initWithString:(NSString *)description calendarFormat:(NSString *)format locale:(id)locale;
- (NSString *)descriptionWithCalendarFormat:(NSString *)format;
- (NSString *)descriptionWithCalendarFormat:(NSString *)format locale:(id)locale;
- (NSString *)descriptionWithLocale:(id)locale;
- (NSCalendarDate *)dateByAddingYears:(NSInteger)years months:(NSInteger)months days:(NSInteger)days
    hours:(NSInteger)hours minutes:(NSInteger)minutes seconds:(NSInteger)seconds;
- (void)years:(NSInteger *)years months:(NSInteger *)months days:(NSInteger *)days
    hours:(NSInteger *)hours minutes:(NSInteger *)minutes seconds:(NSInteger *)seconds sinceDate:(NSCalendarDate *)date;
@end
