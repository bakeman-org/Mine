/* SPDX-License-Identifier: MIT -- bridge the Darwin decimal ABI to the locked ICU decimal engine.
 */
#pragma once
#import <Foundation/NSDecimalNumber.h>
#import <Foundation/NSDictionary.h>
#import <Foundation/NSLocale.h>
#define DECNUMDIGITS 340
#include <algorithm>
#include <charconv>
#include <decNumber.h>
#include <string>
namespace mine::decimal {
using Coefficient = unsigned __int128;
static_assert(sizeof(NSDecimal) == 20 && offsetof(NSDecimal, _mantissa) == 4);
inline NSDecimal nan() {
    NSDecimal d = {};
    d._isNegative = 1;
    return d;
}
inline Coefficient coefficient(const NSDecimal &d) {
    Coefficient v = 0;
    for (int i = std::min((unsigned)d._length, 8u); i > 0; i--)
        v = (v << 16) | d._mantissa[i - 1];
    return v;
}
inline std::string digits(Coefficient n) {
    char buf[40], *p = buf + sizeof(buf);
    do {
        *--p = '0' + n % 10;
        n /= 10;
    } while (n);
    return std::string(p, buf + sizeof(buf));
}
inline NSDecimal pack(Coefficient n, int exp, bool negative, bool compact = true) {
    NSDecimal d = {};
    if (!n)
        return d;
    if (compact)
        while (exp < 127 && n % 10 == 0) {
            n /= 10;
            exp++;
        }
    d._exponent = exp;
    d._isNegative = negative;
    d._isCompact = compact;
    while (n) {
        d._mantissa[d._length++] = (uint16_t)n;
        n >>= 16;
    }
    return d;
}
inline std::string plain(const NSDecimal &d) {
    if (NSDecimalIsNotANumber(&d))
        return "NaN";
    auto n = coefficient(d);
    if (!n)
        return "0";
    std::string s = digits(n);
    int point = (int)s.size() + d._exponent;
    if (point <= 0)
        s = "0." + std::string(-point, '0') + s;
    else if (point > (int)s.size())
        s.append(point - s.size(), '0');
    else if (point < (int)s.size())
        s.insert(point, 1, '.');
    if (d._isNegative)
        s.insert(0, 1, '-');
    return s;
}
inline decContext context(NSRoundingMode mode) {
    decContext c;
    uprv_decContextDefault(&c, DEC_INIT_BASE);
    c.digits = DECNUMDIGITS;
    c.emax = 1000;
    c.emin = -1000;
    c.traps = 0;
    c.round = mode == NSRoundDown      ? DEC_ROUND_FLOOR
              : mode == NSRoundUp      ? DEC_ROUND_CEILING
              : mode == NSRoundBankers ? DEC_ROUND_HALF_EVEN
                                       : DEC_ROUND_HALF_UP;
    return c;
}
inline decNumber from(const NSDecimal &d, decContext &c) {
    decNumber n = {};
    auto s = plain(d);
    uprv_decNumberFromString(&n, s.c_str(), &c);
    return n;
}
inline decNumber quantize(const decNumber &n, int exponent, decContext &c) {
    decNumber quantum = {}, out = {};
    uprv_decNumberFromUInt32(&quantum, 1);
    quantum.exponent = exponent;
    uprv_decNumberQuantize(&out, &n, &quantum, &c);
    return out;
}
inline bool fits(const decNumber &n, Coefficient &v) {
    v = 0;
    constexpr Coefficient max = ~Coefficient(0);
    for (int i = n.digits; i > 0; i--) {
        unsigned digit = n.lsu[i - 1];
        if (v > (max - digit) / 10)
            return false;
        v = v * 10 + digit;
    }
    return true;
}
inline NSCalculationError convert(NSDecimal &out, const decNumber &raw, decContext &c) {
    out = nan();
    if (c.status & DEC_Division_by_zero)
        return NSCalculationDivideByZero;
    if (c.status & DEC_Overflow || decNumberIsInfinite(&raw))
        return NSCalculationOverflow;
    if (c.status & DEC_Underflow)
        return NSCalculationUnderflow;
    if (decNumberIsNaN(&raw))
        return NSCalculationNoError;
    if (decNumberIsZero(&raw)) {
        out = {};
        return c.status & DEC_Inexact ? NSCalculationLossOfPrecision : NSCalculationNoError;
    }
    int exponent = std::max(-128, raw.exponent + std::max(raw.digits - 39, 0));
    if (raw.exponent > 127)
        exponent = 127;
    if (exponent > 127)
        return NSCalculationOverflow;
    for (;;) {
        decNumber n = raw;
        if (n.exponent != exponent)
            n = quantize(raw, exponent, c);
        if (decNumberIsSpecial(&n))
            return NSCalculationOverflow;
        Coefficient v;
        if (fits(n, v)) {
            if (!v && raw.exponent < -128) {
                out = {};
                return NSCalculationUnderflow;
            }
            out = pack(v, n.exponent, decNumberIsNegative(&n));
            return c.status & DEC_Inexact ? NSCalculationLossOfPrecision : NSCalculationNoError;
        }
        if (++exponent > 127)
            return NSCalculationOverflow;
    }
}
inline NSDecimal parse(const char *text) {
    NSDecimal result = nan();
    if (!text)
        return result;
    decContext c = context(NSRoundPlain);
    decNumber n = {};
    uprv_decNumberFromString(&n, text, &c);
    convert(result, n, c);
    return result;
}
inline NSString *separator(id locale) {
    id s = nil;
    if ([locale isKindOfClass:NSLocale.class])
        s = [locale objectForKey:NSLocaleDecimalSeparator];
    else if ([locale isKindOfClass:NSDictionary.class])
        s = [locale objectForKey:NSLocaleDecimalSeparator]
                ?: [locale objectForKey:@"NSDecimalSeparator"];
    return [s isKindOfClass:NSString.class] && [s length] ? s : @".";
}
template <class F>
NSCalculationError calculate(NSDecimal *out, const NSDecimal *a, const NSDecimal *b,
                             NSRoundingMode mode, F op) {
    decContext c = context(mode);
    decNumber x = from(*a, c), y = from(*b, c), n = {};
    op(&n, &x, &y, &c);
    return convert(*out, n, c);
}
} // namespace mine::decimal
