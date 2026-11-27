/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSDecimalNumber.h>
#import <Foundation/NSFormatter.h>
#import <Foundation/NSLocale.h>
#import <Foundation/NSCoder.h>
@class NSAttributedString;
typedef NSUInteger NSNumberFormatterStyle, NSNumberFormatterRoundingMode, NSNumberFormatterBehavior;
enum { NSNumberFormatterBehaviorDefault=0, NSNumberFormatterBehavior10_0=1000,
       NSNumberFormatterBehavior10_4=1040 };
enum {
    NSNumberFormatterNoStyle = 0,
    NSNumberFormatterDecimalStyle = 1,
    NSNumberFormatterCurrencyStyle = 2,
    NSNumberFormatterPercentStyle = 3,
    NSNumberFormatterScientificStyle = 4,
    NSNumberFormatterSpellOutStyle = 5,
    NSNumberFormatterOrdinalStyle = 6,
    NSNumberFormatterCurrencyISOCodeStyle = 8,
    NSNumberFormatterCurrencyPluralStyle = 9,
    NSNumberFormatterCurrencyAccountingStyle = 10
};
enum {
    NSNumberFormatterRoundCeiling = 0,
    NSNumberFormatterRoundFloor = 1,
    NSNumberFormatterRoundDown = 2,
    NSNumberFormatterRoundUp = 3,
    NSNumberFormatterRoundHalfEven = 4,
    NSNumberFormatterRoundHalfDown = 5,
    NSNumberFormatterRoundHalfUp = 6
};
@interface NSNumberFormatter : NSFormatter
- (instancetype)initWithCoder:(NSCoder *)coder;
@property(nonatomic) NSNumberFormatterStyle numberStyle;
@property(nonatomic) NSNumberFormatterBehavior formatterBehavior;
@property(nonatomic, copy) NSAttributedString *attributedStringForZero;
@property(nonatomic, copy) NSLocale *locale;
@property(nonatomic) NSUInteger minimumFractionDigits, maximumFractionDigits, minimumIntegerDigits,
    maximumIntegerDigits, groupingSize, secondaryGroupingSize;
@property(nonatomic) NSNumberFormatterRoundingMode roundingMode;
@property(nonatomic) BOOL usesGroupingSeparator, hasThousandSeparators, generatesDecimalNumbers,
    localizesFormat, allowsFloats;
@property(nonatomic, copy) NSNumber *minimum, *maximum;
@property(nonatomic, getter=isLenient) BOOL lenient;
@property(nonatomic, copy) NSString *decimalSeparator, *groupingSeparator, *thousandSeparator,
    *currencySymbol, *currencyCode, *format, *positiveFormat, *negativeFormat;
@property(nonatomic, copy) NSString *nilSymbol, *zeroSymbol, *notANumberSymbol,
    *positiveInfinitySymbol, *negativeInfinitySymbol;
+ (NSString *)localizedStringFromNumber:(NSNumber *)number
                            numberStyle:(NSNumberFormatterStyle)style;
- (NSString *)stringFromNumber:(NSNumber *)number;
- (NSNumber *)numberFromString:(NSString *)string;
@end
