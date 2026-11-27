/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSCoder.h>
#import <Foundation/NSDate.h>

@interface NSDateInterval : NSObject <NSCopying, NSSecureCoding>
- (instancetype)initWithStartDate:(NSDate *)startDate endDate:(NSDate *)endDate;
- (instancetype)initWithStartDate:(NSDate *)startDate duration:(NSTimeInterval)duration;
@property(readonly, copy) NSDate *startDate, *endDate;
@property(readonly) NSTimeInterval duration;
- (BOOL)containsDate:(NSDate *)date;
- (BOOL)intersectsDateInterval:(NSDateInterval *)interval;
- (NSDateInterval *)intersectionWithDateInterval:(NSDateInterval *)interval;
@end
