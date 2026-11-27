/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSObjCRuntime.h>
#include <limits.h>
typedef NSUInteger NSRoundingMode, NSCalculationError;
enum { NSRoundPlain, NSRoundDown, NSRoundUp, NSRoundBankers };
enum {
    NSCalculationNoError,
    NSCalculationLossOfPrecision,
    NSCalculationUnderflow,
    NSCalculationOverflow,
    NSCalculationDivideByZero
};
#define NSDecimalMaxSize 8
#define NSDecimalNoScale SHRT_MAX
typedef struct {
    signed int _exponent : 8;
    unsigned int _length : 4, _isNegative : 1, _isCompact : 1, _reserved : 18;
    unsigned short _mantissa[NSDecimalMaxSize];
} NSDecimal;
static inline BOOL NSDecimalIsNotANumber(const NSDecimal *d) {
    return !d->_length && d->_isNegative;
}
FOUNDATION_EXPORT void NSDecimalCopy(NSDecimal *, const NSDecimal *);
FOUNDATION_EXPORT void NSDecimalCompact(NSDecimal *);
FOUNDATION_EXPORT NSComparisonResult NSDecimalCompare(const NSDecimal *, const NSDecimal *);
FOUNDATION_EXPORT void NSDecimalRound(NSDecimal *, const NSDecimal *, NSInteger scale,
                                      NSRoundingMode);
FOUNDATION_EXPORT NSCalculationError NSDecimalNormalize(NSDecimal *, NSDecimal *, NSRoundingMode);
FOUNDATION_EXPORT NSCalculationError NSDecimalAdd(NSDecimal *, const NSDecimal *, const NSDecimal *,
                                                  NSRoundingMode);
FOUNDATION_EXPORT NSCalculationError NSDecimalSubtract(NSDecimal *, const NSDecimal *,
                                                       const NSDecimal *, NSRoundingMode);
FOUNDATION_EXPORT NSCalculationError NSDecimalMultiply(NSDecimal *, const NSDecimal *,
                                                       const NSDecimal *, NSRoundingMode);
FOUNDATION_EXPORT NSCalculationError NSDecimalDivide(NSDecimal *, const NSDecimal *,
                                                     const NSDecimal *, NSRoundingMode);
FOUNDATION_EXPORT NSCalculationError NSDecimalPower(NSDecimal *, const NSDecimal *,
                                                    NSUInteger power, NSRoundingMode);
FOUNDATION_EXPORT NSCalculationError NSDecimalMultiplyByPowerOf10(NSDecimal *, const NSDecimal *,
                                                                  short power, NSRoundingMode);
#ifdef __OBJC__
@class NSString;
FOUNDATION_EXPORT NSString *NSDecimalString(const NSDecimal *, id locale);
#endif
