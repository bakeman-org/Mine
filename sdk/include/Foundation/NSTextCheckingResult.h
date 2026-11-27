/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSRange.h>
@class NSRegularExpression;
typedef uint64_t NSTextCheckingType;
enum { NSTextCheckingTypeRegularExpression = 1ULL << 10 };
@interface NSTextCheckingResult : NSObject <NSCopying>
+ (NSTextCheckingResult *)regularExpressionCheckingResultWithRanges:(NSRangePointer)ranges
    count:(NSUInteger)count regularExpression:(NSRegularExpression *)expression;
@property(readonly) NSTextCheckingType resultType;
@property(readonly) NSRange range;
@property(readonly) NSUInteger numberOfRanges;
@property(readonly, retain) NSRegularExpression *regularExpression;
- (NSRange)rangeAtIndex:(NSUInteger)index;
- (NSTextCheckingResult *)resultByAdjustingRangesWithOffset:(NSInteger)offset;
@end
