/* SPDX-License-Identifier: MIT */
#import "MineICU.hpp"
#import <Foundation/NSDictionary.h>
#import <Foundation/NSNumberFormatter.h>
#import <Foundation/NSAttributedString.h>
#include <charconv>
#include <cmath>
#include <memory>
#include <unicode/unum.h>
using namespace mine::intl;
namespace {
using NumberFormat = std::unique_ptr<UNumberFormat, decltype(&unum_close)>;
UNumberFormatStyle style(NSNumberFormatterStyle s) {
    switch (s) {
    case NSNumberFormatterDecimalStyle:
        return UNUM_DECIMAL;
    case NSNumberFormatterCurrencyStyle:
        return UNUM_CURRENCY;
    case NSNumberFormatterPercentStyle:
        return UNUM_PERCENT;
    case NSNumberFormatterScientificStyle:
        return UNUM_SCIENTIFIC;
    case NSNumberFormatterSpellOutStyle:
        return UNUM_SPELLOUT;
    case NSNumberFormatterOrdinalStyle:
        return UNUM_ORDINAL;
    case NSNumberFormatterCurrencyISOCodeStyle:
        return UNUM_CURRENCY_ISO;
    case NSNumberFormatterCurrencyPluralStyle:
        return UNUM_CURRENCY_PLURAL;
    case NSNumberFormatterCurrencyAccountingStyle:
        return UNUM_CURRENCY_ACCOUNTING;
    default:
        return UNUM_PATTERN_DECIMAL;
    }
}
NSString *archivedSymbol(id value) {
    if ([value isKindOfClass:NSString.class]) return value;
    if ([value isKindOfClass:NSAttributedString.class]) return [value string];
    return nil;
}
} // namespace
@implementation NSNumberFormatter {
    NSMutableDictionary *_attributes, *_symbols;
    NSString *_pattern, *_code;
    NSNumberFormatterBehavior _formatterBehavior;
    NSAttributedString *_attributedStringForZero;
}
- (instancetype)init {
    if ((self = [super init])) {
        _locale = [NSLocale.currentLocale copy];
        _attributes = [NSMutableDictionary new];
        _symbols = [NSMutableDictionary new];
        _allowsFloats = YES;
        _formatterBehavior = NSNumberFormatterBehavior10_4;
    }
    return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if (!coder.allowsKeyedCoding)
        mineRaise(NSInvalidUnarchiveOperationException, @"Number formatter requires keyed coding");
    if ((self = [self init])) {
        NSDictionary *attributes = [coder decodeObjectForKey:@"NS.attributes"];
        if (attributes && ![attributes isKindOfClass:NSDictionary.class])
            mineRaise(NSInvalidUnarchiveOperationException, @"Invalid number formatter attributes");
        auto value = [&](NSString *name, NSString *legacy) -> id {
            // NS.attributes is the modern formatter state, including defaults
            // omitted from that dictionary. The parallel NS.* fields describe
            // the 10.0 formatter and must not override the modern defaults.
            return attributes ? attributes[name] : legacy ? [coder decodeObjectForKey:legacy] : nil;
        };
        if (attributes[@"formatterBehavior"])
            self.formatterBehavior = [attributes[@"formatterBehavior"] unsignedIntegerValue];
        self.attributedStringForZero = attributes[@"attributedStringForZero"];
        NSLocale *locale = attributes[@"locale"];
        if (locale) self.locale = locale;
        else if (_formatterBehavior == NSNumberFormatterBehavior10_0) self.locale = NSLocale.systemLocale;
        NSNumber *style = attributes[@"numberStyle"];
        if (style) self.numberStyle = style.unsignedIntegerValue;
        // Modern archives contain the old 10.0 localization fields as well.
        // Their patterns and ICU rounding are described by NS.attributes.
        if (!attributes && [coder containsValueForKey:@"NS.localized"])
            self.localizesFormat = [coder decodeBoolForKey:@"NS.localized"];
        if (attributes[@"localizesFormat"])
            self.localizesFormat = [attributes[@"localizesFormat"] boolValue];
        NSString *positive = value(@"positiveFormat", @"NS.positiveformat");
        NSString *negative = value(@"negativeFormat", @"NS.negativeformat");
        if (positive) self.positiveFormat = positive;
        if (negative) self.negativeFormat = negative;
        struct Option { NSString *name; UNumberFormatAttribute key; };
        const Option options[] = {
            {@"minimumFractionDigits", UNUM_MIN_FRACTION_DIGITS},
            {@"maximumFractionDigits", UNUM_MAX_FRACTION_DIGITS},
            {@"minimumIntegerDigits", UNUM_MIN_INTEGER_DIGITS},
            {@"maximumIntegerDigits", UNUM_MAX_INTEGER_DIGITS},
            {@"groupingSize", UNUM_GROUPING_SIZE},
            {@"secondaryGroupingSize", UNUM_SECONDARY_GROUPING_SIZE},
            {@"usesGroupingSeparator", UNUM_GROUPING_USED},
            {@"alwaysShowsDecimalSeparator", UNUM_DECIMAL_ALWAYS_SHOWN},
            {@"roundingMode", UNUM_ROUNDING_MODE},
            {@"formatWidth", UNUM_FORMAT_WIDTH},
            {@"paddingPosition", UNUM_PADDING_POSITION},
            {@"lenient", UNUM_LENIENT_PARSE}
        };
        for (const auto &option : options)
            if (attributes[option.name]) _attributes[@(option.key)] = attributes[option.name];
        if (!attributes && [coder containsValueForKey:@"NS.hasthousands"])
            self.usesGroupingSeparator = [coder decodeBoolForKey:@"NS.hasthousands"];
        if (attributes[@"allowsFloats"]) self.allowsFloats = [attributes[@"allowsFloats"] boolValue];
        else if (!attributes && [coder containsValueForKey:@"NS.allowsfloats"])
            self.allowsFloats = [coder decodeBoolForKey:@"NS.allowsfloats"];
        self.generatesDecimalNumbers = [attributes[@"generatesDecimalNumbers"] boolValue];
        self.minimum = value(@"minimum", @"NS.min");
        self.maximum = value(@"maximum", @"NS.max");
        NSString *decimal = value(@"decimalSeparator", @"NS.decimal");
        NSString *grouping = value(@"groupingSeparator", @"NS.thousand");
        if (decimal) self.decimalSeparator = decimal;
        if (grouping) self.groupingSeparator = grouping;
        if (attributes[@"currencySymbol"]) self.currencySymbol = attributes[@"currencySymbol"];
        if (attributes[@"currencyCode"]) self.currencyCode = attributes[@"currencyCode"];
        self.nilSymbol = archivedSymbol(value(@"nilSymbol", @"NS.nil"));
        self.zeroSymbol = archivedSymbol(value(@"zeroSymbol", @"NS.zero"));
        self.notANumberSymbol = archivedSymbol(value(@"notANumberSymbol", @"NS.nan"));
        self.positiveInfinitySymbol = archivedSymbol(attributes[@"positiveInfinitySymbol"]);
        self.negativeInfinitySymbol = archivedSymbol(attributes[@"negativeInfinitySymbol"]);
    }
    return self;
}
- (NSNumberFormatterBehavior)formatterBehavior { return _formatterBehavior; }
- (void)setFormatterBehavior:(NSNumberFormatterBehavior)behavior {
    if (behavior == NSNumberFormatterBehaviorDefault)
        behavior = NSNumberFormatterBehavior10_4;
    if (behavior != NSNumberFormatterBehavior10_0 && behavior != NSNumberFormatterBehavior10_4)
        mineRaise(NSInvalidArgumentException,@"Unsupported number formatter behavior");
    _formatterBehavior = behavior;
}
- (NSAttributedString *)attributedStringForZero { return _attributedStringForZero; }
- (void)setAttributedStringForZero:(NSAttributedString *)value {
    if (value && ![value isKindOfClass:NSAttributedString.class])
        mineRaise(NSInvalidArgumentException,@"Invalid attributed zero string");
    NSAttributedString *old = _attributedStringForZero;
    _attributedStringForZero = [value copy];
    [old release];
}
- (NumberFormat)mineFormat {
    UNumberFormatStyle type = style(_numberStyle);
    NSString *pattern = _pattern;
    if (type == UNUM_PATTERN_DECIMAL && !pattern)
        pattern = @"0";
    if (pattern)
        type = UNUM_PATTERN_DECIMAL;
    NSArray *sections = [pattern componentsSeparatedByString:@";"];
    if (sections.count == 3)
        pattern = [NSString stringWithFormat:@"%@;%@", sections[0], sections[2]];
    Units p = units(pattern);
    UErrorCode e = U_ZERO_ERROR;
    NumberFormat f(unum_open(type, p.data(), p.size(),
                             (_locale ?: NSLocale.currentLocale).localeIdentifier.UTF8String, NULL,
                             &e),
                   unum_close);
    if (U_FAILURE(e) || !f) {
        f.reset();
        return f;
    }
    if (_code) {
        Units code = units(_code);
        unum_setTextAttribute(f.get(), UNUM_CURRENCY_CODE, code.data(), code.size(), &e);
    }
    if (_pattern && _localizesFormat) {
        UParseError parse = {};
        unum_applyPattern(f.get(), true, p.data(), p.size(), &parse, &e);
    }
    if (_formatterBehavior == NSNumberFormatterBehavior10_0) {
        // The 10.0 grammar keeps percent as an affix; unlike 10.4 it does
        // not multiply the represented value by one hundred.
        unum_setAttribute(f.get(), UNUM_MULTIPLIER, 1);
        unum_setAttribute(f.get(), UNUM_ROUNDING_MODE, UNUM_ROUND_HALFUP);
    }
    for (NSNumber *key in _attributes)
        unum_setAttribute(f.get(), (UNumberFormatAttribute)key.intValue,
                          [_attributes[key] intValue]);
    for (NSNumber *key in _symbols) {
        Units val = units(_symbols[key]);
        unum_setSymbol(f.get(), (UNumberFormatSymbol)key.intValue, val.data(), val.size(), &e);
    }
    if (_formatterBehavior == NSNumberFormatterBehavior10_0 && !_localizesFormat) {
        UChar decimal = '.';
        unum_setSymbol(f.get(), UNUM_DECIMAL_SEPARATOR_SYMBOL, &decimal, 1, &e);
    }
    if (U_FAILURE(e))
        f.reset();
    return f;
}
- (UNumberFormat *)mineCopyICUFormat { return [self mineFormat].release(); }
- (NSString *)mineZeroString {
    if (_formatterBehavior == NSNumberFormatterBehavior10_0 && _attributedStringForZero)
        return _attributedStringForZero.string;
    NSArray *parts = [_pattern componentsSeparatedByString:@";"];
    if (parts.count == 3) return parts[1];
    // A newly constructed 10.0 formatter retains its zero representation
    // when its positive and negative formats are changed independently.
    // This is separate from both attributedStringForZero and zeroSymbol.
    if (_formatterBehavior == NSNumberFormatterBehavior10_0) return @"0";
    auto f = [self mineFormat];
    return f ? output([&](UChar *p, int32_t size, UErrorCode *e) {
        return unum_formatInt64(f.get(), 0, p, size, NULL, e);
    }) : nil;
}
- (NSString *)positiveFormat {
    NSString *pattern = _pattern ?: self.format;
    return [pattern componentsSeparatedByString:@";"][0];
}
- (void)setPositiveFormat:(NSString *)value {
    if (!value) return;
    // The caller may pass self.format, which is owned by _pattern and is
    // replaced below before the final three-part representation is built.
    NSString *positive = [value copy];
    NSString *negative = [self.negativeFormat copy];
    NSString *zero = _formatterBehavior == NSNumberFormatterBehavior10_0
        ? [[self mineZeroString] copy] : nil;
    self.format = [NSString stringWithFormat:@"%@;%@", positive, negative ?: @""];
    if (!zero) zero = [[self mineZeroString] copy];
    self.format = [NSString stringWithFormat:@"%@;%@;%@", positive, zero ?: @"", negative ?: @""];
    [zero release];
    [negative release];
    [positive release];
}
- (NSString *)negativeFormat {
    NSString *pattern = _pattern ?: self.format;
    NSArray *parts = [pattern componentsSeparatedByString:@";"];
    if (parts.count > 1) return parts[parts.count - 1];
    return [@"-" stringByAppendingString:parts[0]];
}
- (void)setNegativeFormat:(NSString *)value {
    if (!value) return;
    NSString *positive = [self.positiveFormat copy];
    NSString *zero = [[self mineZeroString] copy];
    self.format = [NSString stringWithFormat:@"%@;%@;%@", positive ?: @"", zero ?: @"", value];
    [zero release];
    [positive release];
}
- (NSString *)stringFromNumber:(NSNumber *)n {
    if (!n)
        return _nilSymbol;
    double special = n.doubleValue;
    if (std::isnan(special) && _notANumberSymbol) return _notANumberSymbol;
    if (std::isinf(special)) {
        NSString *symbol = special < 0 ? _negativeInfinitySymbol : _positiveInfinitySymbol;
        if (symbol) return symbol;
    }
    if (_formatterBehavior == NSNumberFormatterBehavior10_0 && _attributedStringForZero &&
        [n compare:@0] == NSOrderedSame)
        return _attributedStringForZero.string;
    if (_zeroSymbol && [n compare:@0] == NSOrderedSame) return _zeroSymbol;
    if ([n compare:@0] == NSOrderedSame &&
        (_formatterBehavior == NSNumberFormatterBehavior10_0 ||
         [_pattern componentsSeparatedByString:@";"].count == 3))
        return [self mineZeroString];
    auto f = [self mineFormat];
    if (!f)
        return nil;
    if ([n isKindOfClass:NSDecimalNumber.class]) {
        NSString *s = n.stringValue;
        return output([&](UChar *p, int32_t size, UErrorCode *e) {
            return unum_formatDecimal(f.get(), s.UTF8String, -1, p, size, NULL, e);
        });
    }
    const char c = n.objCType[0];
    if (c == 'f' || c == 'd')
        return output([&](UChar *p, int32_t size, UErrorCode *e) {
            return unum_formatDouble(f.get(), n.doubleValue, p, size, NULL, e);
        });
    if (strchr("CSILQ", c) && n.unsignedLongLongValue > INT64_MAX) {
        const char *s = n.stringValue.UTF8String;
        return output([&](UChar *p, int32_t size, UErrorCode *e) {
            return unum_formatDecimal(f.get(), s, -1, p, size, NULL, e);
        });
    }
    return output([&](UChar *p, int32_t size, UErrorCode *e) {
        return unum_formatInt64(f.get(), n.longLongValue, p, size, NULL, e);
    });
}
- (NSNumber *)numberFromString:(NSString *)s {
    if (!s.length)
        return nil;
    auto f = [self mineFormat];
    if (!f)
        return nil;
    NSNumber *result = [self mineParseString:s format:f.get()];
    if (!result && _formatterBehavior == NSNumberFormatterBehavior10_0) {
        UErrorCode error = U_ZERO_ERROR;
        const UChar minus = '-', empty = 0;
        unum_setTextAttribute(f.get(), UNUM_POSITIVE_PREFIX, &empty, 0, &error);
        unum_setTextAttribute(f.get(), UNUM_POSITIVE_SUFFIX, &empty, 0, &error);
        unum_setTextAttribute(f.get(), UNUM_NEGATIVE_PREFIX, &minus, 1, &error);
        unum_setTextAttribute(f.get(), UNUM_NEGATIVE_SUFFIX, &empty, 0, &error);
        if (U_SUCCESS(error))
            result = [self mineParseString:s format:f.get()];
    }
    return result;
}
- (NSNumber *)mineParseString:(NSString *)s format:(UNumberFormat *)f {
    unum_setAttribute(f, UNUM_PARSE_INT_ONLY, !_allowsFloats);
    auto text = units(s);
    char storage[128];
    UErrorCode err = U_ZERO_ERROR;
    int32_t end = 0;
    int32_t n =
        unum_parseDecimal(f, text.data(), text.size(), &end, storage, sizeof(storage), &err);
    std::vector<char> expanded;
    const char *bytes = storage;
    if (err == U_BUFFER_OVERFLOW_ERROR) {
        if (n >= INT32_MAX)
            return nil;
        expanded.resize((size_t)n + 1);
        err = U_ZERO_ERROR;
        end = 0;
        n = unum_parseDecimal(f, text.data(), text.size(), &end, expanded.data(),
                              expanded.size(), &err);
        bytes = expanded.data();
    }
    if (U_FAILURE(err) || n <= 0 || end != (int32_t)text.size())
        return nil;
    NSString *decimal = [[[NSString alloc] initWithBytes:bytes
                                                  length:n
                                                encoding:NSASCIIStringEncoding] autorelease];
    NSNumber *result;
    if (_generatesDecimalNumbers)
        result = [NSDecimalNumber decimalNumberWithString:decimal];
    else {
        int64_t v = 0;
        auto a = std::from_chars(bytes, bytes + n, v);
        if (a.ec == std::errc{} && a.ptr == bytes + n)
            result = @(v);
        else {
            uint64_t u = 0;
            auto b = std::from_chars(bytes, bytes + n, u);
            result = b.ec == std::errc{} && b.ptr == bytes + n ? @(u) : @(decimal.doubleValue);
        }
    }
    if ((_minimum && [result compare:_minimum] == NSOrderedAscending) ||
        (_maximum && [result compare:_maximum] == NSOrderedDescending)) return nil;
    return result;
}
- (NSString *)stringForObjectValue:(id)o {
    return !o ? _nilSymbol : [o isKindOfClass:NSNumber.class] ? [self stringFromNumber:o] : nil;
}
- (BOOL)getObjectValue:(id *)out forString:(NSString *)s errorDescription:(NSString **)e {
    NSNumber *n = [self numberFromString:s];
    if (out)
        *out = n;
    if (!n && e)
        *e = @"Invalid number";
    return n != nil;
}
+ (NSString *)localizedStringFromNumber:(NSNumber *)n numberStyle:(NSUInteger)style {
    NSNumberFormatter *f = [[[self alloc] init] autorelease];
    f.numberStyle = style;
    return [f stringFromNumber:n];
}
- (int32_t)mineAttribute:(UNumberFormatAttribute)attr {
    auto f = [self mineFormat];
    return f ? unum_getAttribute(f.get(), attr) : 0;
}
#define OPTION(T, prop, Name, key)                                                                 \
    -(T)prop {                                                                                     \
        return (T)[self mineAttribute:key];                                                        \
    }                                                                                              \
    -(void)set##Name : (T)n {                                                                      \
        _attributes[@(key)] = @(n);                                                                \
    }
OPTION(NSUInteger, minimumFractionDigits, MinimumFractionDigits, UNUM_MIN_FRACTION_DIGITS)
OPTION(NSUInteger, maximumFractionDigits, MaximumFractionDigits, UNUM_MAX_FRACTION_DIGITS)
OPTION(NSUInteger, minimumIntegerDigits, MinimumIntegerDigits, UNUM_MIN_INTEGER_DIGITS)
OPTION(NSUInteger, maximumIntegerDigits, MaximumIntegerDigits, UNUM_MAX_INTEGER_DIGITS)
OPTION(NSUInteger, groupingSize, GroupingSize, UNUM_GROUPING_SIZE)
    OPTION(NSUInteger, secondaryGroupingSize, SecondaryGroupingSize, UNUM_SECONDARY_GROUPING_SIZE)
        OPTION(BOOL, usesGroupingSeparator, UsesGroupingSeparator,
               UNUM_GROUPING_USED) OPTION(BOOL, isLenient, Lenient, UNUM_LENIENT_PARSE)
            OPTION(NSNumberFormatterRoundingMode, roundingMode, RoundingMode, UNUM_ROUNDING_MODE)
#undef OPTION
    - (NSString *)mineSymbol : (UNumberFormatSymbol)s {
    auto f = [self mineFormat];
    return f ? output([&](UChar *p, int32_t n, UErrorCode *e) {
        return unum_getSymbol(f.get(), s, p, n, e);
    })
             : nil;
}
- (void)mineSetSymbol:(NSString *)s key:(UNumberFormatSymbol)key {
    if (s)
        _symbols[@(key)] = [[s copy] autorelease];
    else
        [_symbols removeObjectForKey:@(key)];
}
- (NSString *)decimalSeparator {
    return [self mineSymbol:UNUM_DECIMAL_SEPARATOR_SYMBOL];
}
- (void)setDecimalSeparator:(NSString *)s {
    [self mineSetSymbol:s key:UNUM_DECIMAL_SEPARATOR_SYMBOL];
    [self mineSetSymbol:s key:UNUM_MONETARY_SEPARATOR_SYMBOL];
}
- (NSString *)groupingSeparator {
    return [self mineSymbol:UNUM_GROUPING_SEPARATOR_SYMBOL];
}
- (void)setGroupingSeparator:(NSString *)s {
    [self mineSetSymbol:s key:UNUM_GROUPING_SEPARATOR_SYMBOL];
    [self mineSetSymbol:s key:UNUM_MONETARY_GROUPING_SEPARATOR_SYMBOL];
}
- (NSString *)currencySymbol {
    return [self mineSymbol:UNUM_CURRENCY_SYMBOL];
}
- (void)setCurrencySymbol:(NSString *)s {
    [self mineSetSymbol:s key:UNUM_CURRENCY_SYMBOL];
}
- (NSString *)currencyCode {
    if (_code)
        return _code;
    auto f = [self mineFormat];
    return f ? output([&](UChar *p, int32_t n, UErrorCode *e) {
        return unum_getTextAttribute(f.get(), UNUM_CURRENCY_CODE, p, n, e);
    })
             : nil;
}
- (void)setCurrencyCode:(NSString *)s {
    NSString *old = _code;
    _code = [s copy];
    [old release];
}
- (NSString *)thousandSeparator {
    return self.groupingSeparator;
}
- (void)setThousandSeparator:(NSString *)s {
    self.groupingSeparator = s;
}
- (BOOL)hasThousandSeparators {
    return self.usesGroupingSeparator;
}
- (void)setHasThousandSeparators:(BOOL)b {
    self.usesGroupingSeparator = b;
}
- (NSString *)format {
    if (_pattern) {
        if (_formatterBehavior == NSNumberFormatterBehavior10_0 && _attributedStringForZero) {
            NSArray *parts = [_pattern componentsSeparatedByString:@";"];
            return [NSString stringWithFormat:@"%@;%@;%@", parts[0], _attributedStringForZero.string,
                    parts.count > 1 ? parts[parts.count - 1] : [@"-" stringByAppendingString:parts[0]]];
        }
        return _pattern;
    }
    auto f = [self mineFormat];
    return f ? output([&](UChar *p, int32_t n, UErrorCode *e) {
        return unum_toPattern(f.get(), _localizesFormat, p, n, e);
    })
             : nil;
}
- (void)setFormat:(NSString *)s {
    NSString *old = _pattern;
    _pattern = [s copy];
    [old release];
}
- (id)copyWithZone:(NSZone *)zone {
    NSNumberFormatter *f = [[[self class] alloc] init];
    f.formatterBehavior = _formatterBehavior;
    f.attributedStringForZero = _attributedStringForZero;
    f.numberStyle = _numberStyle;
    f.locale = _locale;
    f.format = _pattern;
    f.currencyCode = _code;
    f.localizesFormat = _localizesFormat;
    f.generatesDecimalNumbers = _generatesDecimalNumbers;
    f.allowsFloats = _allowsFloats;
    f.minimum = _minimum;f.maximum = _maximum;
    f.nilSymbol = _nilSymbol;f.zeroSymbol = _zeroSymbol;f.notANumberSymbol = _notANumberSymbol;
    f.positiveInfinitySymbol = _positiveInfinitySymbol;f.negativeInfinitySymbol = _negativeInfinitySymbol;
    [f->_attributes setDictionary:_attributes];
    [f->_symbols setDictionary:_symbols];
    return f;
}
- (void)dealloc {
    [_attributedStringForZero release];
    [_attributes release];
    [_symbols release];
    [_pattern release];
    [_code release];
    [_locale release];
    [_minimum release];[_maximum release];
    [_nilSymbol release];[_zeroSymbol release];[_notANumberSymbol release];
    [_positiveInfinitySymbol release];[_negativeInfinitySymbol release];
    [super dealloc];
}
@end
