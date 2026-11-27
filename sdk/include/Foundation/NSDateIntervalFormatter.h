/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSDateFormatter.h>
#import <Foundation/NSDateInterval.h>
#import <Foundation/NSCalendar.h>
typedef NSUInteger NSDateIntervalFormatterStyle;
enum {
    NSDateIntervalFormatterNoStyle, NSDateIntervalFormatterShortStyle, NSDateIntervalFormatterMediumStyle,
    NSDateIntervalFormatterLongStyle, NSDateIntervalFormatterFullStyle
};
@interface NSDateIntervalFormatter : NSFormatter
@property(copy) NSLocale *locale;
@property(copy) NSCalendar *calendar;
@property(copy) NSTimeZone *timeZone;
@property(copy) NSString *dateTemplate;
@property NSDateIntervalFormatterStyle dateStyle, timeStyle;
- (NSString *)stringFromDate:(NSDate *)fromDate toDate:(NSDate *)toDate;
- (NSString *)stringFromDateInterval:(NSDateInterval *)interval;
@end
