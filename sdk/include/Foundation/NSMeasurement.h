/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSUnit.h>
@interface NSMeasurement<__covariant UnitType : NSUnit *> : NSObject <NSCopying,NSSecureCoding>
@property(readonly,copy) UnitType unit;
@property(readonly) double doubleValue;
- (instancetype)initWithDoubleValue:(double)value unit:(UnitType)unit;
- (BOOL)canBeConvertedToUnit:(NSUnit *)unit;
- (NSMeasurement *)measurementByConvertingToUnit:(NSUnit *)unit;
- (NSMeasurement *)measurementByAddingMeasurement:(NSMeasurement *)other;
- (NSMeasurement *)measurementBySubtractingMeasurement:(NSMeasurement *)other;
@end
