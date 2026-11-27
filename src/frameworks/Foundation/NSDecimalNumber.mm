/* SPDX-License-Identifier: MIT */
#import "FoundationPrivate.h"
#import "MineDecimal.hpp"
#import <Foundation/NSCharacterSet.h>
#import <Foundation/NSCoder.h>
#include <string.h>
using namespace mine::decimal;
void NSDecimalCopy(NSDecimal *out, const NSDecimal *in) {
    *out = *in;
}
void NSDecimalCompact(NSDecimal *d) {
    if (!NSDecimalIsNotANumber(d))
        *d = pack(coefficient(*d), d->_exponent, d->_isNegative);
}
NSComparisonResult NSDecimalCompare(const NSDecimal *a, const NSDecimal *b) {
    bool xnan = NSDecimalIsNotANumber(a), ynan = NSDecimalIsNotANumber(b);
    if (xnan || ynan)
        return xnan == ynan ? NSOrderedSame : xnan ? NSOrderedAscending : NSOrderedDescending;
    auto c = context(NSRoundPlain);
    auto x = from(*a, c), y = from(*b, c);
    decNumber n = {};
    uprv_decNumberCompare(&n, &x, &y, &c);
    return decNumberIsZero(&n)       ? NSOrderedSame
           : decNumberIsNegative(&n) ? NSOrderedAscending
                                     : NSOrderedDescending;
}
NSString *NSDecimalString(const NSDecimal *d, id locale) {
    auto s = plain(*d);
    NSString *result = [NSString stringWithUTF8String:s.c_str()];
    NSString *sep = separator(locale);
    return [sep isEqual:@"."] ? result
                              : [result stringByReplacingOccurrencesOfString:@"." withString:sep];
}
static NSCalculationError roundToScale(NSDecimal *out, const NSDecimal *d, NSInteger scale,
                                       NSRoundingMode mode) {
    if (scale == NSDecimalNoScale || scale >= 128 || NSDecimalIsNotANumber(d) ||
        (scale >= -127 && d->_exponent >= -scale)) {
        *out = *d;
        return NSCalculationNoError;
    }
    auto c = context(mode);
    auto input = from(*d, c);
    if (scale < -127) {
        bool negative = d->_isNegative;
        *out = {};
        if (decNumberIsZero(&input))
            return NSCalculationNoError;
        if (scale < -166) {
            if ((mode == NSRoundUp && !negative) || (mode == NSRoundDown && negative)) {
                *out = nan();
                return NSCalculationOverflow;
            }
            return NSCalculationLossOfPrecision;
        }
    }
    auto n = quantize(input, (int)-scale, c);
    return convert(*out, n, c);
}
void NSDecimalRound(NSDecimal *out, const NSDecimal *d, NSInteger scale, NSRoundingMode mode) {
    roundToScale(out, d, scale, mode);
}
NSCalculationError NSDecimalNormalize(NSDecimal *a, NSDecimal *b, NSRoundingMode mode) {
    if (NSDecimalIsNotANumber(a) || NSDecimalIsNotANumber(b))
        return NSCalculationNoError;
    auto c = context(mode);
    auto lhs = from(*a, c), rhs = from(*b, c);
    for (int exp = std::min((int)a->_exponent, (int)b->_exponent); exp <= 127; exp++) {
        c.status = 0;
        auto x = quantize(lhs, exp, c), y = quantize(rhs, exp, c);
        Coefficient m, n;
        if (!decNumberIsSpecial(&x) && !decNumberIsSpecial(&y) && fits(x, m) && fits(y, n)) {
            *a = pack(m, exp, decNumberIsNegative(&x), false);
            *b = pack(n, exp, decNumberIsNegative(&y), false);
            a->_exponent = b->_exponent = exp;
            return c.status & DEC_Inexact ? NSCalculationLossOfPrecision : NSCalculationNoError;
        }
    }
    return NSCalculationOverflow;
}
#define DEC_BINARY(Name, fn)                                                                       \
    NSCalculationError NSDecimal##Name(NSDecimal *out, const NSDecimal *a, const NSDecimal *b,     \
                                       NSRoundingMode mode) {                                      \
        return calculate(out, a, b, mode, fn);                                                     \
    }
DEC_BINARY(Add, uprv_decNumberAdd)
DEC_BINARY(Subtract, uprv_decNumberSubtract) DEC_BINARY(Multiply, uprv_decNumberMultiply)
#undef DEC_BINARY
    NSCalculationError
    NSDecimalDivide(NSDecimal *out, const NSDecimal *a, const NSDecimal *b, NSRoundingMode mode) {
    if (!coefficient(*b) && !NSDecimalIsNotANumber(b)) {
        *out = nan();
        return NSCalculationDivideByZero;
    }
    return calculate(out, a, b, mode, uprv_decNumberDivide);
}
NSCalculationError NSDecimalPower(NSDecimal *out, const NSDecimal *a, NSUInteger p,
                                  NSRoundingMode mode) {
    NSDecimal power = pack(p, 0, false);
    return calculate(out, a, &power, mode, uprv_decNumberPower);
}
NSCalculationError NSDecimalMultiplyByPowerOf10(NSDecimal *out, const NSDecimal *a, short p,
                                                NSRoundingMode mode) {
    auto c = context(mode);
    auto x = from(*a, c);
    x.exponent += p;
    return convert(*out, x, c);
}
NSExceptionName const NSDecimalNumberExactnessException = @"NSDecimalNumberExactnessException";
NSExceptionName const NSDecimalNumberOverflowException = @"NSDecimalNumberOverflowException";
NSExceptionName const NSDecimalNumberUnderflowException = @"NSDecimalNumberUnderflowException";
NSExceptionName const NSDecimalNumberDivideByZeroException =
    @"NSDecimalNumberDivideByZeroException";
@implementation NSDecimalNumberHandler {
    NSRoundingMode _mode;
    short _scale;
    BOOL _raises[5];
}
+ (NSDecimalNumberHandler *)defaultDecimalNumberHandler {
    static NSDecimalNumberHandler *shared;
    @synchronized(NSDecimalNumberHandler.class) {
        if (!shared)
            shared = [[self alloc] initWithRoundingMode:NSRoundPlain
                                                  scale:NSDecimalNoScale
                                       raiseOnExactness:NO
                                        raiseOnOverflow:YES
                                       raiseOnUnderflow:YES
                                    raiseOnDivideByZero:YES];
        return shared;
    }
}
+ (instancetype)decimalNumberHandlerWithRoundingMode:(NSRoundingMode)m
                                               scale:(short)s
                                    raiseOnExactness:(BOOL)x
                                     raiseOnOverflow:(BOOL)o
                                    raiseOnUnderflow:(BOOL)u
                                 raiseOnDivideByZero:(BOOL)z {
    return [[[self alloc] initWithRoundingMode:m
                                         scale:s
                              raiseOnExactness:x
                               raiseOnOverflow:o
                              raiseOnUnderflow:u
                           raiseOnDivideByZero:z] autorelease];
}
- (instancetype)initWithRoundingMode:(NSRoundingMode)m
                               scale:(short)s
                    raiseOnExactness:(BOOL)x
                     raiseOnOverflow:(BOOL)o
                    raiseOnUnderflow:(BOOL)u
                 raiseOnDivideByZero:(BOOL)z {
    if ((self = [super init])) {
        _mode = m;
        _scale = s;
        _raises[1] = x;
        _raises[2] = u;
        _raises[3] = o;
        _raises[4] = z;
    }
    return self;
}
- (NSRoundingMode)roundingMode {
    return _mode;
}
- (short)scale {
    return _scale;
}
- (NSDecimalNumber *)exceptionDuringOperation:(SEL)op
                                        error:(NSCalculationError)error
                                  leftOperand:(NSDecimalNumber *)a
                                 rightOperand:(NSDecimalNumber *)b {
    if (error <= 4 && _raises[error]) {
        NSString *names[] = {nil, NSDecimalNumberExactnessException,
                             NSDecimalNumberUnderflowException, NSDecimalNumberOverflowException,
                             NSDecimalNumberDivideByZeroException};
        mineRaise(names[error], @"Decimal arithmetic signalled an error");
    }
    return error == NSCalculationUnderflow  ? [NSDecimalNumber zero]
           : error >= NSCalculationOverflow ? [NSDecimalNumber notANumber]
                                            : nil;
}
@end
namespace {
id<NSDecimalNumberBehaviors> overrideBehavior;
NSDecimal parseLocale(NSString *s, id locale) {
    if (!s)
        return nan();
    s = [s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSString *sep = separator(locale);
    if (![sep isEqual:@"."])
        s = [s stringByReplacingOccurrencesOfString:sep withString:@"."];
    if ([s lengthOfBytesUsingEncoding:NSUTF8StringEncoding] != strlen(s.UTF8String ?: ""))
        return nan();
    return parse(s.UTF8String);
}
NSDecimal floating(double d) {
    char value[64];
    auto r = std::to_chars(value, value + sizeof(value) - 1, d);
    if (r.ec != std::errc{})
        return nan();
    *r.ptr = 0;
    return parse(value);
}
unsigned long long integerValue(NSDecimal d) {
    auto n = coefficient(d);
    if (d._exponent < 0) {
        for (int i = d._exponent; i < 0 && n; i++)
            n /= 10;
    }
    unsigned long long out = (unsigned long long)n;
    for (int i = 0; i < d._exponent; i++)
        out *= 10;
    return d._isNegative ? 0 - out : out;
}
} // namespace
@implementation NSNumber (NSDecimalNumberExtensions)
- (NSDecimal)decimalValue {
    const char c = self.objCType[0];
    return c == 'f' || c == 'd' ? floating(self.doubleValue) : parse(self.stringValue.UTF8String);
}
@end
@implementation NSDecimalNumber {
    NSDecimal _decimal;
}
+ (BOOL)supportsSecureCoding {
    return YES;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if (!coder.allowsKeyedCoding)
        mineRaise(NSInvalidUnarchiveOperationException, @"Decimal numbers require keyed coding");
    NSInteger exponent = [coder decodeIntegerForKey:@"NS.exponent"];
    NSInteger length = [coder decodeIntegerForKey:@"NS.length"];
    NSInteger byteOrder = [coder decodeIntegerForKey:@"NS.mantissa.bo"];
    NSUInteger byteCount = 0;
    const uint8_t *bytes = [coder decodeBytesForKey:@"NS.mantissa" returnedLength:&byteCount];
    if (exponent < -128 || exponent > 127 || length < 0 || length > 8 ||
        byteCount != 16 || !bytes || (byteOrder != 1 && byteOrder != 2))
        mineRaise(NSInvalidUnarchiveOperationException, @"Invalid archived decimal representation");
    NSDecimal decimal = {};
    decimal._exponent = exponent;
    decimal._length = length;
    decimal._isNegative = [coder decodeBoolForKey:@"NS.negative"];
    decimal._isCompact = [coder decodeBoolForKey:@"NS.compact"];
    for (NSUInteger i = 0; i < 8; ++i)
        decimal._mantissa[i] = byteOrder == 1
            ? uint16_t(bytes[2 * i]) | (uint16_t(bytes[2 * i + 1]) << 8)
            : (uint16_t(bytes[2 * i]) << 8) | uint16_t(bytes[2 * i + 1]);
    return [self initWithDecimal:decimal];
}
+ (id<NSDecimalNumberBehaviors>)defaultBehavior {
    @synchronized(NSDecimalNumber.class) {
        return overrideBehavior ? [[(id)overrideBehavior retain] autorelease]
                                : [NSDecimalNumberHandler defaultDecimalNumberHandler];
    }
}
+ (void)setDefaultBehavior:(id<NSDecimalNumberBehaviors>)b {
    @synchronized(NSDecimalNumber.class) {
        id prior = overrideBehavior;
        overrideBehavior = [(id)b retain];
        [prior release];
    }
}
+ (instancetype)decimalNumberWithDecimal:(NSDecimal)d {
    return [[[self alloc] initWithDecimal:d] autorelease];
}
+ (instancetype)decimalNumberWithString:(NSString *)s {
    return [[[self alloc] initWithString:s] autorelease];
}
+ (instancetype)decimalNumberWithString:(NSString *)s locale:(id)l {
    return [[[self alloc] initWithString:s locale:l] autorelease];
}
+ (instancetype)decimalNumberWithMantissa:(unsigned long long)n
                                 exponent:(short)e
                               isNegative:(BOOL)b {
    return [[[self alloc] initWithMantissa:n exponent:e isNegative:b] autorelease];
}
- (instancetype)initWithDecimal:(NSDecimal)d {
    if ((self = [super init])) {
        _decimal = d;
        if (_decimal._length > 8)
            _decimal = nan();
        NSDecimalCompact(&_decimal);
    }
    return self;
}
- (instancetype)initWithString:(NSString *)s {
    return [self initWithString:s locale:nil];
}
- (instancetype)initWithString:(NSString *)s locale:(id)l {
    return [self initWithDecimal:parseLocale(s, l)];
}
- (instancetype)initWithMantissa:(unsigned long long)n exponent:(short)e isNegative:(BOOL)b {
    NSDecimal seed = pack(n, 0, b), out;
    NSDecimalMultiplyByPowerOf10(&out, &seed, e, NSRoundPlain);
    return [self initWithDecimal:out];
}
#define FROM_INT(Name, T)                                                                          \
    -(instancetype)initWith##Name : (T)n {                                                         \
        return                                                                                     \
            [self initWithDecimal:pack(n < 0 ? Coefficient(0) - Coefficient(n) : Coefficient(n),   \
                                       0, n < 0)];                                                 \
    }
FROM_INT(Char, signed char)
    FROM_INT(Short, short) FROM_INT(Int, int) FROM_INT(Long, long) FROM_INT(LongLong, long long)
        FROM_INT(Integer, NSInteger)
#undef FROM_INT
#define FROM_UNSIGNED(Name, T)                                                                     \
    -(instancetype)initWith##Name : (T)n {                                                         \
        return [self initWithDecimal:pack(n, 0, false)];                                           \
    }
            FROM_UNSIGNED(UnsignedChar, unsigned char) FROM_UNSIGNED(UnsignedShort, unsigned short)
                FROM_UNSIGNED(UnsignedInt, unsigned int) FROM_UNSIGNED(UnsignedLong, unsigned long)
                    FROM_UNSIGNED(UnsignedLongLong, unsigned long long)
                        FROM_UNSIGNED(UnsignedInteger, NSUInteger)
#undef FROM_UNSIGNED
    - (instancetype)initWithBool : (BOOL)b {
    return [self initWithDecimal:pack(b != 0, 0, false)];
}
- (instancetype)initWithDouble:(double)n {
    return [self initWithDecimal:floating(n)];
}
- (instancetype)initWithFloat:(float)n {
    return [self initWithDouble:n];
}
+ (NSDecimalNumber *)mineConstant:(NSUInteger)i {
    static NSDecimalNumber *constants[5];
    @synchronized(NSDecimalNumber.class) {
        if (!constants[i]) {
            NSDecimal d = i == 0   ? NSDecimal{}
                          : i == 1 ? pack(1, 0, false)
                          : i == 2 ? nan()
                                   : pack(~Coefficient(0), 127, i == 4);
            constants[i] = [[NSDecimalNumber alloc] initWithDecimal:d];
        }
        return constants[i];
    }
}
+ (NSDecimalNumber *)zero {
    return [self mineConstant:0];
}
+ (NSDecimalNumber *)one {
    return [self mineConstant:1];
}
+ (NSDecimalNumber *)notANumber {
    return [self mineConstant:2];
}
+ (NSDecimalNumber *)maximumDecimalNumber {
    return [self mineConstant:3];
}
+ (NSDecimalNumber *)minimumDecimalNumber {
    return [self mineConstant:4];
}
- (const char *)objCType {
    return @encode(double);
}
- (void)getValue:(void *)p size:(NSUInteger)n {
    if (!p || n < sizeof(double))
        mineRaise(NSInvalidArgumentException, @"Decimal number requires room for a double");
    double d = self.doubleValue;
    memcpy(p, &d, sizeof(d));
}
- (void)getValue:(void *)p {
    [self getValue:p size:sizeof(double)];
}
- (NSDecimal)decimalValue {
    return _decimal;
}
- (NSString *)stringValue {
    return NSDecimalString(&_decimal, nil);
}
- (NSString *)description {
    return self.stringValue;
}
- (NSString *)descriptionWithLocale:(id)l {
    return NSDecimalString(&_decimal, l);
}
- (double)doubleValue {
    return strtod(plain(_decimal).c_str(), NULL);
}
- (float)floatValue {
    return (float)self.doubleValue;
}
#define AS_INT(Name, T)                                                                            \
    -(T)Name##Value {                                                                              \
        return (T)integerValue(_decimal);                                                          \
    }
AS_INT(char, signed char)
    AS_INT(unsignedChar, unsigned char) AS_INT(short, short) AS_INT(unsignedShort, unsigned short)
        AS_INT(int, int) AS_INT(unsignedInt, unsigned int) AS_INT(long, long)
            AS_INT(unsignedLong, unsigned long) AS_INT(longLong, long long)
                AS_INT(unsignedLongLong, unsigned long long) AS_INT(integer, NSInteger)
                    AS_INT(unsignedInteger, NSUInteger)
#undef AS_INT
    - (BOOL)boolValue {
    return coefficient(_decimal) != 0;
}
- (NSComparisonResult)compare:(NSNumber *)n {
    NSDecimal other = n.decimalValue;
    return NSDecimalCompare(&_decimal, &other);
}
- (NSDecimalNumber *)mineResult:(NSDecimal)d
                          error:(NSCalculationError)e
                          other:(NSDecimalNumber *)other
                       behavior:(id<NSDecimalNumberBehaviors>)b
                       selector:(SEL)op {
    if (e <= NSCalculationLossOfPrecision && [b scale] != NSDecimalNoScale) {
        auto rounded = roundToScale(&d, &d, [b scale], [b roundingMode]);
        e = std::max(e, rounded);
    }
    if (e) {
        NSDecimalNumber *replacement = [b exceptionDuringOperation:op
                                                             error:e
                                                       leftOperand:self
                                                      rightOperand:other];
        if (replacement)
            return replacement;
    }
    return [NSDecimalNumber decimalNumberWithDecimal:d];
}
#define ARITHMETIC(Name, Func)                                                                     \
    -(NSDecimalNumber *)decimalNumberBy##Name : (NSDecimalNumber *)other {                         \
        return [self decimalNumberBy##Name:other withBehavior:[NSDecimalNumber defaultBehavior]];  \
    }                                                                                              \
    -(NSDecimalNumber *)decimalNumberBy##Name : (NSDecimalNumber *)other withBehavior              \
        : (id<NSDecimalNumberBehaviors>)b {                                                        \
        if (!other)                                                                                \
            mineRaise(NSInvalidArgumentException, @"Missing decimal operand");                     \
        if (!b)                                                                                    \
            b = [NSDecimalNumber defaultBehavior];                                                 \
        NSDecimal rhs = other.decimalValue, out;                                                   \
        auto e = Func(&out, &_decimal, &rhs, [b roundingMode]);                                    \
        return [self mineResult:out                                                                \
                          error:e                                                                  \
                          other:other                                                              \
                       behavior:b                                                                  \
                       selector:@selector(decimalNumberBy##Name:)];                                \
    }
ARITHMETIC(Adding, NSDecimalAdd)
    ARITHMETIC(Subtracting, NSDecimalSubtract) ARITHMETIC(MultiplyingBy, NSDecimalMultiply)
        ARITHMETIC(DividingBy, NSDecimalDivide)
#undef ARITHMETIC
    - (NSDecimalNumber *)decimalNumberByRaisingToPower : (NSUInteger)n {
    return [self decimalNumberByRaisingToPower:n withBehavior:[NSDecimalNumber defaultBehavior]];
}
- (NSDecimalNumber *)decimalNumberByRaisingToPower:(NSUInteger)n
                                      withBehavior:(id<NSDecimalNumberBehaviors>)b {
    if (!b)
        b = [NSDecimalNumber defaultBehavior];
    NSDecimal out;
    auto e = NSDecimalPower(&out, &_decimal, n, [b roundingMode]);
    return [self mineResult:out
                      error:e
                      other:nil
                   behavior:b
                   selector:@selector(decimalNumberByRaisingToPower:)];
}
- (NSDecimalNumber *)decimalNumberByMultiplyingByPowerOf10:(short)n {
    return [self decimalNumberByMultiplyingByPowerOf10:n
                                          withBehavior:[NSDecimalNumber defaultBehavior]];
}
- (NSDecimalNumber *)decimalNumberByMultiplyingByPowerOf10:(short)n
                                              withBehavior:(id<NSDecimalNumberBehaviors>)b {
    if (!b)
        b = [NSDecimalNumber defaultBehavior];
    NSDecimal out;
    auto e = NSDecimalMultiplyByPowerOf10(&out, &_decimal, n, [b roundingMode]);
    return [self mineResult:out
                      error:e
                      other:nil
                   behavior:b
                   selector:@selector(decimalNumberByMultiplyingByPowerOf10:)];
}
- (NSDecimalNumber *)decimalNumberByRoundingAccordingToBehavior:(id<NSDecimalNumberBehaviors>)b {
    if (!b)
        b = [NSDecimalNumber defaultBehavior];
    return [self mineResult:_decimal error:NSCalculationNoError other:nil behavior:b selector:_cmd];
}
@end
