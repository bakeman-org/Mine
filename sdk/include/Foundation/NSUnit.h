/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSString.h>
#import <Foundation/NSCoder.h>
@interface NSUnit : NSObject <NSCopying,NSSecureCoding>
@property(readonly,copy) NSString *symbol;
- (instancetype)initWithSymbol:(NSString *)symbol;
@end
@interface NSUnitConverter : NSObject <NSCopying,NSSecureCoding>
- (double)baseUnitValueFromValue:(double)value;
- (double)valueFromBaseUnitValue:(double)base;
@end
@interface NSUnitConverterLinear : NSUnitConverter
@property(readonly) double coefficient, constant;
- (instancetype)initWithCoefficient:(double)coefficient;
- (instancetype)initWithCoefficient:(double)coefficient constant:(double)constant;
@end
@interface NSDimension : NSUnit
@property(readonly,copy) NSUnitConverter *converter;
+ (instancetype)baseUnit;
- (instancetype)initWithSymbol:(NSString *)symbol converter:(NSUnitConverter *)converter;
@end
@interface NSUnitDuration : NSDimension
+ (instancetype)hours;
+ (instancetype)minutes;
+ (instancetype)seconds;
+ (instancetype)milliseconds;
+ (instancetype)microseconds;
+ (instancetype)nanoseconds;
+ (instancetype)picoseconds;
@end
@interface NSUnitInformationStorage : NSDimension
+ (instancetype)bytes;
+ (instancetype)bits;
+ (instancetype)kilobytes;
+ (instancetype)megabytes;
+ (instancetype)gigabytes;
+ (instancetype)kibibytes;
+ (instancetype)mebibytes;
+ (instancetype)gibibytes;
@end
