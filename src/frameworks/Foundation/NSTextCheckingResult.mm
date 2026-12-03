/* SPDX-License-Identifier: MIT */
#import <Foundation/NSTextCheckingResult.h>
#import <Foundation/NSRegularExpression.h>
#import "FoundationPrivate.h"
#include <stdint.h>
@implementation NSTextCheckingResult {
    NSRange *_ranges;
    NSUInteger _count;
    NSRegularExpression *_expression;
}
+ (NSTextCheckingResult *)regularExpressionCheckingResultWithRanges:(NSRangePointer)ranges
    count:(NSUInteger)count regularExpression:(NSRegularExpression *)expression {
    if (!ranges || !count || !expression)
        mineRaise(NSInvalidArgumentException, @"Regular expression result requires ranges and an expression");
    NSTextCheckingResult *r = [[self alloc] init];
    r->_ranges = (NSRange *)mineAlloc(count, sizeof(NSRange));
    r->_count = count;
    for (NSUInteger i = 0; i < count; ++i) r->_ranges[i] = ranges[i];
    r->_expression = [expression retain];
    return [r autorelease];
}
- (void)dealloc { free(_ranges); [_expression release]; [super dealloc]; }
- (id)copyWithZone:(NSZone *)zone { return [self retain]; }
- (NSTextCheckingType)resultType { return NSTextCheckingTypeRegularExpression; }
- (NSRange)range { return [self rangeAtIndex:0]; }
- (NSUInteger)numberOfRanges { return _count; }
- (NSRegularExpression *)regularExpression { return _expression; }
- (NSRange)rangeAtIndex:(NSUInteger)i {
    if (i >= _count) mineRaise(NSRangeException, @"Capture group index is outside the result");
    return _ranges[i];
}
- (NSTextCheckingResult *)resultByAdjustingRangesWithOffset:(NSInteger)offset {
    NSRange *ranges = (NSRange *)mineAlloc(_count, sizeof(NSRange));
    @try {
        for (NSUInteger i = 0; i < _count; ++i) {
            ranges[i] = _ranges[i];
            if (ranges[i].location == NSNotFound) continue;
            __int128 location = (__int128)ranges[i].location + offset;
            if (location < 0 || location >= NSNotFound || location + ranges[i].length > NSUIntegerMax)
                mineRaise(NSRangeException, @"Adjusted match range exceeds address space");
            ranges[i].location = (NSUInteger)location;
        }
        return [NSTextCheckingResult regularExpressionCheckingResultWithRanges:ranges
            count:_count regularExpression:_expression];
    } @finally { free(ranges); }
}
@end

@interface NSDataDetector : NSRegularExpression
@end

@implementation NSDataDetector {
    NSTextCheckingType _checkingTypes;
}
- (instancetype)initWithPattern:(NSString *)p options:(NSRegularExpressionOptions)o error:(NSError **)e {
    (void)p; (void)o; (void)e;
    if ((self = [super initWithPattern:@"\x00\x00" options:0 error:NULL])) _checkingTypes = 0;
    return self;
}
- (instancetype)initWithCheckingTypes:(NSTextCheckingType)t {
    if ((self = [super initWithPattern:@"\x00\x00" options:0 error:NULL])) _checkingTypes = t;
    return self;
}
+ (NSDataDetector *)dataDetectorWithTypes:(NSTextCheckingType)t error:(NSError **)e {
    (void)e;
    return [[self alloc] initWithCheckingTypes:t];
}
- (NSTextCheckingType)checkingTypes { return _checkingTypes; }
- (NSArray *)matchesInString:(NSString *)s options:(NSMatchingOptions)o range:(NSRange)r {
    (void)s; (void)o; (void)r; return @[];
}
@end
