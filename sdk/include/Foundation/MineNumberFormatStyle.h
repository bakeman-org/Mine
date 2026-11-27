/* SPDX-License-Identifier: MIT -- real ICU-backed backend for the Swift
 * FloatingPointFormatStyle / IntegerFormatStyle API.
 * The scale of a style (e.g. 100 for FloatingPointFormatStyle.Percent, 1 for
 * IntegerFormatStyle.Percent) is an explicit spec field, so the value scaling
 * stays visible to the caller instead of hiding inside a percent pattern. */
#pragma once
#import <objc/NSObject.h>
@class NSString, NSNumber;

enum {
    MineNumberFormatStyleNumber = 0,
    MineNumberFormatStylePercent = 1,
    MineNumberFormatStyleCurrency = 2,
    MineNumberFormatStyleScientific = 3
};
enum {
    MineNumberFormatPrecisionNone = 0,
    MineNumberFormatPrecisionSignificantDigits = 1,
    MineNumberFormatPrecisionIntegerAndFraction = 2
};
enum {
    MineNumberFormatNotationAutomatic = 0,
    MineNumberFormatNotationScientific = 1,
    MineNumberFormatNotationCompactName = 2
};
enum {
    MineNumberFormatRoundingAwayFromZero = 1,
    MineNumberFormatRoundingToNearestOrAwayFromZero = 2,
    MineNumberFormatRoundingToNearestOrEven = 3,
    MineNumberFormatRoundingUp = 4,
    MineNumberFormatRoundingDown = 5,
    MineNumberFormatRoundingTowardZero = 6
};
enum {
    MineCurrencyPresentationStandard = 0,
    MineCurrencyPresentationNarrow = 1,
    MineCurrencyPresentationISOCode = 2,
    MineCurrencyPresentationFullName = 3
};

typedef struct MineNumberFormatSpec {
    int32_t style;
    int32_t grouping;              /* 1 = group with locale separators */
    int32_t signPositive;          /* 1 = show "+" on positive values */
    int32_t signNegative;          /* 1 = show the locale minus sign */
    int32_t signZero;              /* 1 = show a sign on zero */
    int32_t decimalSeparatorAlways;
    int32_t roundingRule;
    int32_t notation;
    int32_t precisionKind;
    int32_t significantMin, significantMax;   /* -1 = unbounded */
    int32_t minInteger, maxInteger, minFraction, maxFraction; /* -1 = unset */
    int32_t hasScale;
    double scale;                  /* multiplicand, e.g. 100 for percent */
    int32_t hasIncrement;
    double increment;
    int32_t currencyPresentation;
    int32_t currencyAccounting;
    const char *currencyCode;
    const char *localeIdentifier;
} MineNumberFormatSpec;

/* An immutable formatter instance. Every method returns nil when the locale,
 * currency or spec cannot produce a real result; callers must not treat nil as
 * an empty successful format. */
@interface MineNumberFormatter : NSObject
+ (nullable instancetype)formatterWithSpec:(const MineNumberFormatSpec *)spec;
- (nullable NSString *)stringFromDouble:(double)value;
- (nullable NSString *)stringFromInteger:(long long)value;
- (nullable NSString *)stringFromDecimalString:(NSString *)value;
/* Full-string parsing in the formatter's own style. lenient trims surrounding
 * whitespace only; it never accepts trailing unconsumed text. */
- (nullable NSNumber *)numberFromString:(NSString *)text lenient:(BOOL)lenient;
- (nullable NSString *)decimalStringFromString:(NSString *)text lenient:(BOOL)lenient;
@property(readonly, copy) NSString *decimalSeparator;
@property(readonly, copy) NSString *groupingSeparator;
@property(readonly, copy) NSString *percentSymbol;
@property(readonly, copy) NSString *currencySymbol;
@end
