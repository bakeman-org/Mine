/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSValue.h>
@class NSString;
@interface NSNumber : NSValue
#define MINE_NUMBER_API(Name, getter, T, SwiftGetter)                                           \
    + (NSNumber * _Nonnull)numberWith##Name:(T)value;                                           \
    - (instancetype _Nonnull)initWith##Name:(T)value __attribute__((swift_name("init(value:)")));  \
    @property(readonly) T getter __attribute__((swift_name(SwiftGetter)));
MINE_NUMBER_API(Char, charValue, signed char, "int8Value")
MINE_NUMBER_API(UnsignedChar, unsignedCharValue, unsigned char, "uint8Value")
MINE_NUMBER_API(Short, shortValue, short, "int16Value")
MINE_NUMBER_API(UnsignedShort, unsignedShortValue, unsigned short, "uint16Value")
MINE_NUMBER_API(Int, intValue, int, "int32Value")
MINE_NUMBER_API(UnsignedInt, unsignedIntValue, unsigned int, "uint32Value")
MINE_NUMBER_API(LongLong, longLongValue, long long, "int64Value")
MINE_NUMBER_API(UnsignedLongLong, unsignedLongLongValue, unsigned long long, "uint64Value")
MINE_NUMBER_API(Integer, integerValue, NSInteger, "intValue")
MINE_NUMBER_API(UnsignedInteger, unsignedIntegerValue, NSUInteger, "uintValue")
MINE_NUMBER_API(Float, floatValue, float, "floatValue")
MINE_NUMBER_API(Double, doubleValue, double, "doubleValue")
MINE_NUMBER_API(Bool, boolValue, BOOL, "boolValue")
#undef MINE_NUMBER_API
+ (NSNumber * _Nonnull)numberWithLong:(long)value;
+ (NSNumber * _Nonnull)numberWithUnsignedLong:(unsigned long)value;
- (instancetype _Nonnull)initWithLong:(long)value;
- (instancetype _Nonnull)initWithUnsignedLong:(unsigned long)value;
@property(readonly) long longValue;
@property(readonly) unsigned long unsignedLongValue;
- (NSComparisonResult)compare:(NSNumber *)number;
- (BOOL)isEqualToNumber:(NSNumber *)number;
@property(readonly, copy) NSString *stringValue;
- (NSString *)descriptionWithLocale:(id)locale;
@end
