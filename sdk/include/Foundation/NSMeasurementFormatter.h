/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSMeasurement.h>
#import <Foundation/NSNumberFormatter.h>
typedef NSInteger NSFormattingUnitStyle;
enum { NSFormattingUnitStyleShort=1, NSFormattingUnitStyleMedium, NSFormattingUnitStyleLong };
typedef NSUInteger NSMeasurementFormatterUnitOptions;
enum { NSMeasurementFormatterUnitOptionsProvidedUnit=1, NSMeasurementFormatterUnitOptionsNaturalScale=2,
       NSMeasurementFormatterUnitOptionsTemperatureWithoutUnit=4 };
@interface NSMeasurementFormatter : NSFormatter <NSSecureCoding>
@property NSMeasurementFormatterUnitOptions unitOptions;
@property NSFormattingUnitStyle unitStyle;
@property(copy) NSLocale *locale;
@property(copy) NSNumberFormatter *numberFormatter;
- (NSString *)stringFromMeasurement:(NSMeasurement *)measurement;
- (NSString *)stringFromUnit:(NSUnit *)unit;
@end
