/* SPDX-License-Identifier: MIT -- real ICU number formatting/parsing backend
 * shared by the Swift FormatStyle value types.
 *
 * Design: the style's scale (100 for FloatingPointFormatStyle.Percent, 1 for
 * IntegerFormatStyle.Percent) is applied to the value with exact decimal
 * arithmetic here, and the formatter itself uses the plain number *grammar* so
 * digit limits behave like the reference implementation. Locale affixes
 * (currency symbol placement, percent sign and its spacing) are copied from the
 * corresponding ICU style, which keeps them byte-identical to the locale data
 * Foundation uses.
 *
 * Compact notation needs the ICU 60+ number skeleton API that this libicucore
 * does not expose, so those styles report failure instead of silently emitting
 * an unrelated representation. */
#import "FoundationPrivate.h"
#import "MineICU.hpp"
#import <Foundation/MineNumberFormatStyle.h>
#import <Foundation/NSCharacterSet.h>
#import <Foundation/NSDecimalNumber.h>
#import <Foundation/NSNumber.h>
#include <charconv>
#include <cmath>
#include <cstring>
#include <unicode/unum.h>
using namespace mine::intl;

namespace {
UNumberFormatStyle affixStyle(const MineNumberFormatSpec &spec) {
    switch (spec.style) {
    case MineNumberFormatStylePercent:
        return UNUM_PERCENT;
    case MineNumberFormatStyleCurrency:
        if (spec.currencyAccounting && spec.currencyPresentation == MineCurrencyPresentationStandard)
            return UNUM_CURRENCY_ACCOUNTING;
        switch (spec.currencyPresentation) {
        case MineCurrencyPresentationISOCode:
            return UNUM_CURRENCY_ISO;
        case MineCurrencyPresentationFullName:
            return UNUM_CURRENCY_PLURAL;
        default:
            return UNUM_CURRENCY;
        }
    default:
        return UNUM_DECIMAL;
    }
}

UNumberFormatStyle numberStyle(const MineNumberFormatSpec &spec) {
    if (spec.notation == MineNumberFormatNotationScientific)
        return UNUM_SCIENTIFIC;
    return UNUM_DECIMAL;
}

UNumberFormatRoundingMode legacyRounding(int32_t rule) {
    switch (rule) {
    case MineNumberFormatRoundingAwayFromZero: return UNUM_ROUND_UP;
    case MineNumberFormatRoundingToNearestOrAwayFromZero: return UNUM_ROUND_HALFUP;
    case MineNumberFormatRoundingUp: return UNUM_ROUND_CEILING;
    case MineNumberFormatRoundingDown: return UNUM_ROUND_FLOOR;
    case MineNumberFormatRoundingTowardZero: return UNUM_ROUND_DOWN;
    default: return UNUM_ROUND_HALFEVEN;
    }
}

/* Copies the four affix attributes from a freshly opened `sourceStyle`
 * formatter. The currency code selects that locale's symbol for the currency. */
BOOL copyAffixes(UNumberFormat *destination, const MineNumberFormatSpec &spec,
                 UNumberFormatStyle sourceStyle) {
    UErrorCode error = U_ZERO_ERROR;
    UNumberFormat *source = unum_open(sourceStyle, nullptr, 0, spec.localeIdentifier, nullptr,
                                      &error);
    if (!source || U_FAILURE(error)) {
        if (source)
            unum_close(source);
        return NO;
    }
    if (spec.currencyCode && *spec.currencyCode) {
        error = U_ZERO_ERROR;
        Units code = units([NSString stringWithUTF8String:spec.currencyCode]);
        unum_setTextAttribute(source, UNUM_CURRENCY_CODE, code.data(), code.size(), &error);
    }
    const UNumberFormatTextAttribute attributes[] = {UNUM_POSITIVE_PREFIX, UNUM_POSITIVE_SUFFIX,
                                                     UNUM_NEGATIVE_PREFIX, UNUM_NEGATIVE_SUFFIX};
    BOOL copied = NO;
    for (UNumberFormatTextAttribute attribute : attributes) {
        UChar buffer[64];
        error = U_ZERO_ERROR;
        int32_t count = unum_getTextAttribute(source, attribute, buffer, 64, &error);
        if (U_SUCCESS(error) && count >= 0 && count <= 64) {
            error = U_ZERO_ERROR;
            unum_setTextAttribute(destination, attribute, buffer, count, &error);
            copied = YES;
        }
    }
    unum_close(source);
    return copied;
}

/* Fraction digits ICU assigns to a currency in this locale (the currency minor
 * unit, e.g. 2 for USD and 0 for JPY), or -1 when it cannot be queried. */
int32_t currencyFractionDigits(const MineNumberFormatSpec &spec) {
    UErrorCode error = U_ZERO_ERROR;
    UNumberFormat *currency = unum_open(UNUM_CURRENCY, nullptr, 0, spec.localeIdentifier, nullptr,
                                        &error);
    if (!currency || U_FAILURE(error)) {
        if (currency)
            unum_close(currency);
        return -1;
    }
    if (spec.currencyCode && *spec.currencyCode) {
        error = U_ZERO_ERROR;
        Units code = units([NSString stringWithUTF8String:spec.currencyCode]);
        unum_setTextAttribute(currency, UNUM_CURRENCY_CODE, code.data(), code.size(), &error);
    }
    int32_t digits = unum_getAttribute(currency, UNUM_MAX_FRACTION_DIGITS);
    unum_close(currency);
    return digits;
}

void configureFormat(UNumberFormat *format, const MineNumberFormatSpec &spec, BOOL signAffix) {
    UErrorCode error = U_ZERO_ERROR;
    // The public style scales the value; ICU's own percent multiplier must not
    // scale it a second time.
    unum_setAttribute(format, UNUM_MULTIPLIER, 1);
    unum_setAttribute(format, UNUM_GROUPING_USED, spec.grouping ? 1 : 0);
    if (spec.decimalSeparatorAlways)
        unum_setAttribute(format, UNUM_DECIMAL_ALWAYS_SHOWN, 1);
    unum_setAttribute(format, UNUM_ROUNDING_MODE, legacyRounding(spec.roundingRule));
    if (spec.hasIncrement && spec.increment > 0)
        unum_setDoubleAttribute(format, UNUM_ROUNDING_INCREMENT, spec.increment);
    switch (spec.precisionKind) {
    case MineNumberFormatPrecisionSignificantDigits:
        unum_setAttribute(format, UNUM_SIGNIFICANT_DIGITS_USED, 1);
        if (spec.significantMin >= 0)
            unum_setAttribute(format, UNUM_MIN_SIGNIFICANT_DIGITS, spec.significantMin);
        if (spec.significantMax >= 0)
            unum_setAttribute(format, UNUM_MAX_SIGNIFICANT_DIGITS, spec.significantMax);
        break;
    case MineNumberFormatPrecisionIntegerAndFraction:
        if (spec.minInteger >= 0)
            unum_setAttribute(format, UNUM_MIN_INTEGER_DIGITS, spec.minInteger);
        if (spec.maxInteger >= 0)
            unum_setAttribute(format, UNUM_MAX_INTEGER_DIGITS, spec.maxInteger);
        if (spec.minFraction >= 0)
            unum_setAttribute(format, UNUM_MIN_FRACTION_DIGITS, spec.minFraction);
        if (spec.maxFraction >= 0)
            unum_setAttribute(format, UNUM_MAX_FRACTION_DIGITS, spec.maxFraction);
        break;
    default:
        if (spec.style == MineNumberFormatStyleCurrency) {
            // Currency defaults are the currency's own minor units (2 for USD,
            // 0 for JPY), which is what ICU's monetary style computes.
            int32_t digits = currencyFractionDigits(spec);
            if (digits >= 0) {
                unum_setAttribute(format, UNUM_MIN_FRACTION_DIGITS, digits);
                unum_setAttribute(format, UNUM_MAX_FRACTION_DIGITS, digits);
            }
        } else if (spec.notation != MineNumberFormatNotationScientific) {
            // The reference default precision keeps up to six fractional
            // digits; ICU's decimal style alone stops at three.
            unum_setAttribute(format, UNUM_MIN_FRACTION_DIGITS, 0);
            unum_setAttribute(format, UNUM_MAX_FRACTION_DIGITS, 6);
        }
        break;
    }
    if (spec.currencyCode && *spec.currencyCode) {
        error = U_ZERO_ERROR;
        Units code = units([NSString stringWithUTF8String:spec.currencyCode]);
        unum_setTextAttribute(format, UNUM_CURRENCY_CODE, code.data(), code.size(), &error);
    }
    if (affixStyle(spec) != numberStyle(spec))
        copyAffixes(format, spec, affixStyle(spec));
    if (signAffix) {
        // Prepend "+" to the locale's own positive prefix, e.g. "+$1.00".
        UChar existing[64];
        UErrorCode prefixError = U_ZERO_ERROR;
        int32_t count = unum_getTextAttribute(format, UNUM_POSITIVE_PREFIX, existing, 64,
                                              &prefixError);
        if (U_FAILURE(prefixError) || count < 0 || count >= 64)
            count = 0;
        UChar combined[65];
        combined[0] = '+';
        for (int32_t i = 0; i < count; ++i)
            combined[i + 1] = existing[i];
        prefixError = U_ZERO_ERROR;
        unum_setTextAttribute(format, UNUM_POSITIVE_PREFIX, combined, count + 1, &prefixError);
    }
}
} // namespace

@implementation MineNumberFormatter {
    UNumberFormat *_signedFormat;  /* carries the explicit "+" positive prefix */
    UNumberFormat *_plainFormat;
    UNumberFormat *_parseFormat;
    UNumberFormat *_specialFormat; /* NaN/Infinity carry the style's affixes */
    BOOL _allowsFraction;
    BOOL _signedPositive;
    BOOL _signedZero;
    BOOL _showsNegativeSign;
    double _multiplier;
}

+ (instancetype)formatterWithSpec:(const MineNumberFormatSpec *)spec {
    if (!spec || !spec->localeIdentifier)
        return nil;
    if (spec->notation == MineNumberFormatNotationCompactName)
        return nil;
    MineNumberFormatter *result = [[[self alloc] init] autorelease];
    if (![result mineBuild:spec])
        return nil;
    return result;
}

- (BOOL)mineBuild:(const MineNumberFormatSpec *)spec {
    UErrorCode error = U_ZERO_ERROR;
    _signedPositive = spec->signPositive != 0 || spec->signZero != 0;
    _signedZero = spec->signZero != 0;
    _showsNegativeSign = spec->signNegative != 0;
    _multiplier = spec->hasScale ? spec->scale : 1.0;
    UNumberFormatStyle style = numberStyle(*spec);
    _signedFormat = unum_open(style, nullptr, 0, spec->localeIdentifier, nullptr, &error);
    if (!_signedFormat || U_FAILURE(error)) {
        if (_signedFormat)
            unum_close(_signedFormat);
        _signedFormat = nullptr;
        return NO;
    }
    configureFormat(_signedFormat, *spec, YES);
    error = U_ZERO_ERROR;
    _plainFormat = unum_open(style, nullptr, 0, spec->localeIdentifier, nullptr, &error);
    if (!_plainFormat || U_FAILURE(error)) {
        if (_plainFormat)
            unum_close(_plainFormat);
        _plainFormat = nullptr;
        unum_close(_signedFormat);
        _signedFormat = nullptr;
        return NO;
    }
    configureFormat(_plainFormat, *spec, NO);
    _allowsFraction = YES;
    if (spec->precisionKind == MineNumberFormatPrecisionIntegerAndFraction &&
        spec->maxFraction == 0 && spec->minFraction <= 0)
        _allowsFraction = NO;
    // Parsing needs its own instance because UNUM_PARSE_INT_ONLY is a format
    // attribute that would otherwise leak into the formatting state. The percent
    // style parses the locale's percent affixes; the formatter grammar keeps the
    // style's digit limits.
    error = U_ZERO_ERROR;
    UNumberFormatStyle parseStyle = spec->style == MineNumberFormatStylePercent
        ? UNUM_PERCENT : style;
    _parseFormat = unum_open(parseStyle, nullptr, 0, spec->localeIdentifier, nullptr, &error);
    if (!_parseFormat || U_FAILURE(error)) {
        if (_parseFormat)
            unum_close(_parseFormat);
        _parseFormat = nullptr;
        unum_close(_signedFormat);
        unum_close(_plainFormat);
        _signedFormat = nullptr;
        _plainFormat = nullptr;
        return NO;
    }
    configureFormat(_parseFormat, *spec, NO);
    // ICU's decimal grammar drops the affixes for NaN; the percent/currency
    // styles keep them, so non-finite values are formatted by that instance.
    UNumberFormatStyle specialStyle = affixStyle(*spec);
    if (specialStyle != style) {
        error = U_ZERO_ERROR;
        _specialFormat = unum_open(specialStyle, nullptr, 0, spec->localeIdentifier, nullptr,
                                   &error);
        if (_specialFormat && U_SUCCESS(error)) {
            UErrorCode specialError = U_ZERO_ERROR;
            unum_setAttribute(_specialFormat, UNUM_MULTIPLIER, 1);
            if (spec->currencyCode && *spec->currencyCode) {
                Units code = units([NSString stringWithUTF8String:spec->currencyCode]);
                unum_setTextAttribute(_specialFormat, UNUM_CURRENCY_CODE, code.data(),
                                      code.size(), &specialError);
            }
            if (spec->signPositive) {
                UChar existing[64];
                UErrorCode prefixError = U_ZERO_ERROR;
                int32_t count = unum_getTextAttribute(_specialFormat, UNUM_POSITIVE_PREFIX,
                                                      existing, 64, &prefixError);
                if (U_SUCCESS(prefixError) && count >= 0 && count < 64) {
                    UChar combined[65];
                    combined[0] = '+';
                    for (int32_t i = 0; i < count; ++i)
                        combined[i + 1] = existing[i];
                    prefixError = U_ZERO_ERROR;
                    unum_setTextAttribute(_specialFormat, UNUM_POSITIVE_PREFIX, combined,
                                          count + 1, &prefixError);
                }
            }
        } else {
            if (_specialFormat)
                unum_close(_specialFormat);
            _specialFormat = nullptr;
        }
    }
    return YES;
}

- (void)dealloc {
    if (_signedFormat)
        unum_close(_signedFormat);
    if (_plainFormat)
        unum_close(_plainFormat);
    if (_parseFormat)
        unum_close(_parseFormat);
    if (_specialFormat)
        unum_close(_specialFormat);
    [super dealloc];
}

- (UNumberFormat *)formatForValue:(double)value {
    BOOL positive = value > 0 || (value == 0 && _signedZero);
    return _signedPositive && positive ? _signedFormat : _plainFormat;
}

- (double)scaled:(double)value {
    return _multiplier == 1.0 ? value : value * _multiplier;
}

/* Composes the non-finite spelling from ICU's own symbols and the locale
 * affixes. ICU 53's pattern formatter emits a bare "NaN" without affixes, while
 * the skeleton formatter Foundation uses keeps them ("NaN%", "$NaN", "-∞%"),
 * so the affix text is taken from the style's real attributes and symbols. */
- (NSString *)nonFiniteString:(double)value {
    if (!_specialFormat)
        return nil;
    BOOL finiteSign = std::isnan(value) ? NO : value < 0;
    BOOL negative = _showsNegativeSign && finiteSign;
    UErrorCode error = U_ZERO_ERROR;
    UNumberFormatSymbol symbol = std::isnan(value) ? UNUM_NAN_SYMBOL : UNUM_INFINITY_SYMBOL;
    UChar token[32];
    int32_t tokenLength = unum_getSymbol(_specialFormat, symbol, token, 32, &error);
    if (U_FAILURE(error) || tokenLength < 0 || tokenLength > 32)
        return nil;
    UChar prefix[64], suffix[64];
    error = U_ZERO_ERROR;
    int32_t prefixLength = unum_getTextAttribute(
        _specialFormat, negative ? UNUM_NEGATIVE_PREFIX : UNUM_POSITIVE_PREFIX, prefix, 64, &error);
    if (U_FAILURE(error) || prefixLength < 0 || prefixLength > 64)
        prefixLength = 0;
    error = U_ZERO_ERROR;
    int32_t suffixLength = unum_getTextAttribute(
        _specialFormat, negative ? UNUM_NEGATIVE_SUFFIX : UNUM_POSITIVE_SUFFIX, suffix, 64, &error);
    if (U_FAILURE(error) || suffixLength < 0 || suffixLength > 64)
        suffixLength = 0;
    std::vector<UChar> text;
    text.reserve((size_t)(prefixLength + tokenLength + suffixLength));
    text.insert(text.end(), prefix, prefix + prefixLength);
    text.insert(text.end(), token, token + tokenLength);
    text.insert(text.end(), suffix, suffix + suffixLength);
    return string(text.data(), (int32_t)text.size());
}

- (NSString *)stringFromDouble:(double)value {
    if (!std::isfinite(value)) {
        NSString *special = [self nonFiniteString:value];
        if (special)
            return special;
    }
    UNumberFormat *format = [self formatForValue:value];
    if (!format)
        return nil;
    double input = _showsNegativeSign ? [self scaled:value] : [self scaled:std::fabs(value)];
    return output([&](UChar *p, int32_t size, UErrorCode *e) {
        return unum_formatDouble(format, input, p, size, nullptr, e);
    });
}

- (NSString *)stringFromInteger:(long long)value {
    UNumberFormat *format = [self formatForValue:(double)value];
    if (!format)
        return nil;
    long long input = _showsNegativeSign ? value : (value < 0 ? -value : value);
    if (_multiplier != 1.0) {
        double scaled = (double)input * _multiplier;
        return output([&](UChar *p, int32_t size, UErrorCode *e) {
            return unum_formatDouble(format, scaled, p, size, nullptr, e);
        });
    }
    return output([&](UChar *p, int32_t size, UErrorCode *e) {
        return unum_formatInt64(format, input, p, size, nullptr, e);
    });
}

- (NSString *)stringFromDecimalString:(NSString *)value {
    if (!value)
        return nil;
    NSDecimalNumber *number = [NSDecimalNumber decimalNumberWithString:value];
    if (!number)
        return nil;
    if (!_showsNegativeSign && [number compare:@0] == NSOrderedAscending)
        number = [number decimalNumberByMultiplyingBy:
                  [NSDecimalNumber decimalNumberWithString:@"-1"]];
    if (_multiplier != 1.0) {
        NSDecimalNumber *scale = [NSDecimalNumber decimalNumberWithString:
                                  [NSString stringWithFormat:@"%.17g", _multiplier]];
        number = [number decimalNumberByMultiplyingBy:scale];
    }
    UNumberFormat *format = [self formatForValue:value.doubleValue];
    if (!format)
        return nil;
    NSString *text = number.stringValue;
    return output([&](UChar *p, int32_t size, UErrorCode *e) {
        return unum_formatDecimal(format, text.UTF8String, (int32_t)text.length, p, size,
                                  nullptr, e);
    });
}

- (NSString *)trimmed:(NSString *)text lenient:(BOOL)lenient {
    NSString *input = text ?: @"";
    if (!lenient)
        return input;
    NSCharacterSet *space = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    NSUInteger start = 0, end = input.length;
    while (start < end && [space longCharacterIsMember:[input characterAtIndex:start]])
        ++start;
    while (end > start && [space longCharacterIsMember:[input characterAtIndex:end - 1]])
        --end;
    return [input substringWithRange:NSMakeRange(start, end - start)];
}

- (NSString *)decimalStringFromString:(NSString *)text lenient:(BOOL)lenient {
    if (!_parseFormat)
        return nil;
    NSString *input = [self trimmed:text lenient:lenient];
    if (!input.length)
        return nil;
    unum_setAttribute(_parseFormat, UNUM_PARSE_INT_ONLY, _allowsFraction ? 0 : 1);
    auto value = units(input);
    char storage[128];
    UErrorCode error = U_ZERO_ERROR;
    int32_t end = 0;
    int32_t n = unum_parseDecimal(_parseFormat, value.data(), value.size(), &end, storage,
                                  sizeof(storage), &error);
    std::vector<char> expanded;
    const char *bytes = storage;
    if (error == U_BUFFER_OVERFLOW_ERROR) {
        if (n < 0 || n >= INT32_MAX)
            return nil;
        expanded.resize((size_t)n + 1);
        error = U_ZERO_ERROR;
        end = 0;
        n = unum_parseDecimal(_parseFormat, value.data(), value.size(), &end, expanded.data(),
                              expanded.size(), &error);
        bytes = expanded.data();
    }
    if (U_FAILURE(error) || n <= 0 || end != (int32_t)value.size())
        return nil;
    NSString *decimal = [[[NSString alloc] initWithBytes:bytes length:(NSUInteger)n
                                                 encoding:NSASCIIStringEncoding] autorelease];
    if (!decimal || _multiplier == 1.0)
        return decimal;
    NSDecimalNumber *parsed = [NSDecimalNumber decimalNumberWithString:decimal];
    if (!parsed)
        return nil;
    NSDecimalNumber *scale = [NSDecimalNumber decimalNumberWithString:
                              [NSString stringWithFormat:@"%.17g", _multiplier]];
    return [parsed decimalNumberByDividingBy:scale].stringValue;
}

- (NSNumber *)numberFromString:(NSString *)text lenient:(BOOL)lenient {
    NSString *decimal = [self decimalStringFromString:text lenient:lenient];
    if (!decimal)
        return nil;
    int64_t integer = 0;
    const char *bytes = decimal.UTF8String;
    size_t length = strlen(bytes);
    auto parsed = std::from_chars(bytes, bytes + length, integer);
    if (parsed.ec == std::errc{} && parsed.ptr == bytes + length)
        return @(integer);
    return @(decimal.doubleValue);
}

- (NSString *)mineSymbol:(UNumberFormatSymbol)symbol {
    if (!_plainFormat)
        return nil;
    return output([&](UChar *p, int32_t n, UErrorCode *e) {
        return unum_getSymbol(_plainFormat, symbol, p, n, e);
    });
}

- (NSString *)decimalSeparator { return [self mineSymbol:UNUM_DECIMAL_SEPARATOR_SYMBOL]; }
- (NSString *)groupingSeparator { return [self mineSymbol:UNUM_GROUPING_SEPARATOR_SYMBOL]; }
- (NSString *)percentSymbol { return [self mineSymbol:UNUM_PERCENT_SYMBOL]; }
- (NSString *)currencySymbol { return [self mineSymbol:UNUM_CURRENCY_SYMBOL]; }
@end
