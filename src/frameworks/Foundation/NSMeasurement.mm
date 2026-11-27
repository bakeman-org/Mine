/* SPDX-License-Identifier: MIT */
#import "MineICU.hpp"
#import <Foundation/NSMeasurementFormatter.h>
#import <Foundation/NSCharacterSet.h>
#include <cmath>
#include <memory>
#include <unicode/uameasureformat.h>

@implementation NSUnit
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithSymbol:(NSString *)symbol {
    if ((self=[super init])) { if (!symbol) { [self release]; return nil; } _symbol=[symbol copy]; }
    return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder { return [self initWithSymbol:[coder decodeObjectOfClass:NSString.class forKey:@"symbol"]]; }
- (void)encodeWithCoder:(NSCoder *)coder { [coder encodeObject:_symbol forKey:@"symbol"]; }
- (id)copyWithZone:(NSZone *)zone { return [self retain]; }
- (BOOL)isEqual:(id)object {return self==object || ([object class]==self.class && [_symbol isEqual:[object symbol]]);}
- (NSUInteger)hash { return _symbol.hash; }
- (NSString *)description { return _symbol; }
- (void)dealloc { [_symbol release]; [super dealloc]; }
@end

@implementation NSUnitConverter
+ (BOOL)supportsSecureCoding { return YES; }
- (id)copyWithZone:(NSZone *)zone { return [self retain]; }
- (instancetype)initWithCoder:(NSCoder *)coder { return [self init]; }
- (void)encodeWithCoder:(NSCoder *)coder {}
- (double)baseUnitValueFromValue:(double)value { return value; }
- (double)valueFromBaseUnitValue:(double)value { return value; }
@end
@implementation NSUnitConverterLinear
- (instancetype)initWithCoefficient:(double)c { return [self initWithCoefficient:c constant:0]; }
- (instancetype)initWithCoefficient:(double)c constant:(double)k { if ((self=[super init])) {_coefficient=c; _constant=k;} return self; }
- (double)baseUnitValueFromValue:(double)x { return x*_coefficient+_constant; }
- (double)valueFromBaseUnitValue:(double)x { return (x-_constant)/_coefficient; }
- (instancetype)initWithCoder:(NSCoder *)coder {return [self initWithCoefficient:[coder decodeDoubleForKey:@"coefficient"] constant:[coder decodeDoubleForKey:@"constant"]];}
- (void)encodeWithCoder:(NSCoder *)coder {[coder encodeDouble:_coefficient forKey:@"coefficient"];[coder encodeDouble:_constant forKey:@"constant"];}
- (BOOL)isEqual:(id)object { return [object isKindOfClass:NSUnitConverterLinear.class] &&
    _coefficient==[(NSUnitConverterLinear *)object coefficient] && _constant==[(NSUnitConverterLinear *)object constant]; }
- (NSUInteger)hash { return @(_coefficient).hash ^ @(_constant).hash; }
@end
@implementation NSDimension
+ (instancetype)baseUnit { [self doesNotRecognizeSelector:_cmd]; return nil; }
- (instancetype)initWithSymbol:(NSString *)symbol converter:(NSUnitConverter *)converter {
    if ((self=[super initWithSymbol:symbol])) { if (!converter) { [self release]; return nil; } _converter=[converter copy]; } return self;
}
- (instancetype)initWithCoder:(NSCoder *)c { return [self initWithSymbol:[c decodeObjectOfClass:NSString.class forKey:@"symbol"]
                                                converter:[c decodeObjectOfClass:NSUnitConverter.class forKey:@"converter"]]; }
- (void)encodeWithCoder:(NSCoder *)c { [super encodeWithCoder:c]; [c encodeObject:_converter forKey:@"converter"]; }
- (BOOL)isEqual:(id)object { return [super isEqual:object] && [_converter isEqual:[object converter]]; }
- (NSUInteger)hash { return super.hash ^ _converter.hash; }
- (void)dealloc { [_converter release]; [super dealloc]; }
@end
@implementation NSUnitDuration
+ (instancetype)baseUnit { return self.seconds; }
#define DURATION(Name, Symbol, Factor) \
+ (instancetype)Name { static NSUnitDuration *unit; @synchronized(NSUnitDuration.class) { \
    if (!unit) { NSUnitConverterLinear *c=[[NSUnitConverterLinear alloc] initWithCoefficient:Factor]; \
        unit=[[NSUnitDuration alloc] initWithSymbol:@Symbol converter:c]; [c release]; } } return unit; }
DURATION(hours,"hr",3600.)
DURATION(minutes,"min",60.)
DURATION(seconds,"sec",1.)
DURATION(milliseconds,"ms",.001)
DURATION(microseconds,"µs",1e-6)
DURATION(nanoseconds,"ns",1e-9)
DURATION(picoseconds,"ps",1e-12)
#undef DURATION
@end

@implementation NSUnitInformationStorage
+ (instancetype)baseUnit { return self.bytes; }
#define INFO_UNIT(Name, Symbol, Factor) \
+ (instancetype)Name { static NSUnitInformationStorage *unit; @synchronized(NSUnitInformationStorage.class) { \
    if (!unit) { NSUnitConverterLinear *c=[[NSUnitConverterLinear alloc] initWithCoefficient:Factor]; \
        unit=[[NSUnitInformationStorage alloc] initWithSymbol:@Symbol converter:c]; [c release]; } } return unit; }
INFO_UNIT(bytes,"B",1.)
INFO_UNIT(bits,"bit",0.125)
INFO_UNIT(kilobytes,"kB",1000.)
INFO_UNIT(megabytes,"MB",1e6)
INFO_UNIT(gigabytes,"GB",1e9)
INFO_UNIT(kibibytes,"KiB",1024.)
INFO_UNIT(mebibytes,"MiB",1048576.)
INFO_UNIT(gibibytes,"GiB",1073741824.)
#undef INFO_UNIT
@end

@implementation NSMeasurement
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithDoubleValue:(double)value unit:(NSUnit *)unit {
    if ((self=[super init])) { if (!unit) { [self release]; return nil; } _doubleValue=value; _unit=[unit copy]; } return self;
}
- (instancetype)initWithCoder:(NSCoder *)c { return [self initWithDoubleValue:[c decodeDoubleForKey:@"value"]
                                                                    unit:[c decodeObjectOfClass:NSUnit.class forKey:@"unit"]]; }
- (void)encodeWithCoder:(NSCoder *)c { [c encodeDouble:_doubleValue forKey:@"value"]; [c encodeObject:_unit forKey:@"unit"]; }
- (id)copyWithZone:(NSZone *)zone { return [self retain]; }
- (BOOL)canBeConvertedToUnit:(NSUnit *)unit {
    return [_unit isEqual:unit] || ([_unit isKindOfClass:NSDimension.class] && _unit.class==unit.class);
}
- (double)mineValueInUnit:(NSUnit *)unit {
    if ([_unit isEqual:unit]) return _doubleValue;
    if (![self canBeConvertedToUnit:unit]) mineRaise(NSInvalidArgumentException,@"Cannot convert between incompatible measurement units");
    double base=[((NSDimension *)_unit).converter baseUnitValueFromValue:_doubleValue];
    return [((NSDimension *)unit).converter valueFromBaseUnitValue:base];
}
- (NSMeasurement *)measurementByConvertingToUnit:(NSUnit *)unit {
    return [[[NSMeasurement alloc] initWithDoubleValue:[self mineValueInUnit:unit] unit:unit] autorelease];
}
- (NSMeasurement *)mineCombine:(NSMeasurement *)other sign:(double)sign {
    NSUnit *unit=_unit;
    if (![_unit isEqual:other.unit] && [_unit isKindOfClass:NSDimension.class]) unit=[(Class)_unit.class baseUnit];
    return [[[NSMeasurement alloc] initWithDoubleValue:[self mineValueInUnit:unit]+sign*[other mineValueInUnit:unit] unit:unit] autorelease];
}
- (NSMeasurement *)measurementByAddingMeasurement:(NSMeasurement *)other { return [self mineCombine:other sign:1]; }
- (NSMeasurement *)measurementBySubtractingMeasurement:(NSMeasurement *)other { return [self mineCombine:other sign:-1]; }
- (BOOL)isEqual:(id)obj {
    return self==obj || ([obj isKindOfClass:NSMeasurement.class] && [self canBeConvertedToUnit:[obj unit]] &&
                         [self mineValueInUnit:[obj unit]]==[obj doubleValue]);
}
- (NSUInteger)hash {
    double base=[_unit isKindOfClass:NSDimension.class] ? [((NSDimension *)_unit).converter baseUnitValueFromValue:_doubleValue] : _doubleValue;
    return @(base).hash;
}
- (NSString *)description {return [NSString stringWithFormat:@"%@ %@",@(_doubleValue),_unit.symbol];}
- (void)dealloc { [_unit release]; [super dealloc]; }
@end

@interface NSNumberFormatter (MineMeasureFormat)
- (UNumberFormat *)mineCopyICUFormat;
@end
@implementation NSMeasurementFormatter
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)init {
    if ((self=[super init])) {
        _unitStyle=NSFormattingUnitStyleMedium; _locale=[NSLocale.currentLocale copy];
        _numberFormatter=[NSNumberFormatter new]; _numberFormatter.numberStyle=NSNumberFormatterDecimalStyle;
        _numberFormatter.locale=_locale;
    }
    return self;
}
- (void)setLocale:(NSLocale *)value {
    NSLocale *next=[(value ?: NSLocale.currentLocale) copy];[_locale release];_locale=next;_numberFormatter.locale=next;
}
- (NSUnit *)mineDisplayUnit:(NSMeasurement *)measurement {
    if (!(_unitOptions&NSMeasurementFormatterUnitOptionsNaturalScale) || (_unitOptions&NSMeasurementFormatterUnitOptionsProvidedUnit) ||
        ![measurement.unit isKindOfClass:NSUnitDuration.class]) return measurement.unit;
    double seconds=std::abs([[measurement measurementByConvertingToUnit:NSUnitDuration.seconds] doubleValue]);
    return seconds>=3600 ? NSUnitDuration.hours : seconds>=60 ? NSUnitDuration.minutes : seconds>=1 || seconds==0 ?
           NSUnitDuration.seconds : seconds>=.001 ? NSUnitDuration.milliseconds : seconds>=1e-6 ? NSUnitDuration.microseconds :
           seconds>=1e-9 ? NSUnitDuration.nanoseconds : NSUnitDuration.picoseconds;
}
- (NSString *)mineFormat:(double)value unit:(NSUnit *)unit nameOnly:(BOOL)nameOnly {
    UAMeasureUnit measure;
    if ([unit isEqual:NSUnitDuration.seconds]) measure=UAMEASUNIT_DURATION_SECOND;
    else if ([unit isEqual:NSUnitDuration.minutes]) measure=UAMEASUNIT_DURATION_MINUTE;
    else if ([unit isEqual:NSUnitDuration.hours]) measure=UAMEASUNIT_DURATION_HOUR;
    else if ([unit isEqual:NSUnitDuration.milliseconds]) measure=UAMEASUNIT_DURATION_MILLISECOND;
    else return nameOnly?unit.symbol:[NSString stringWithFormat:@"%@ %@",[_numberFormatter stringFromNumber:@(value)],unit.symbol];
    UAMeasureFormatWidth width=_unitStyle==NSFormattingUnitStyleLong?UAMEASFMT_WIDTH_WIDE:
                               _unitStyle==NSFormattingUnitStyleShort?UAMEASFMT_WIDTH_NARROW:UAMEASFMT_WIDTH_SHORT;
    UErrorCode error=U_ZERO_ERROR;
    std::unique_ptr<UAMeasureFormat,decltype(&uameasfmt_close)> format(
        uameasfmt_open(_locale.localeIdentifier.UTF8String,width,[_numberFormatter mineCopyICUFormat],&error),uameasfmt_close);
    if (U_FAILURE(error) || !format) return nil;
    UFieldPosition pos={UNUM_INTEGER_FIELD,0,0};
    NSString *result=mine::intl::output([&](UChar *buf,int32_t cap,UErrorCode *status) {
        return uameasfmt_formatGetPosition(format.get(),value,measure,buf,cap,&pos,status);
    });
    if (!nameOnly || !result || pos.endIndex<=pos.beginIndex) return result;
    NSMutableString *unitName=[[result mutableCopy] autorelease];
    [unitName deleteCharactersInRange:NSMakeRange(pos.beginIndex,pos.endIndex-pos.beginIndex)];
    return [unitName stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}
- (NSString *)stringFromMeasurement:(NSMeasurement *)m {
    if (!m) return nil;
    NSUnit *unit=[self mineDisplayUnit:m];
    return [self mineFormat:[m mineValueInUnit:unit] unit:unit nameOnly:NO];
}
- (NSString *)stringFromUnit:(NSUnit *)unit { return unit?[self mineFormat:1 unit:unit nameOnly:YES]:nil; }
- (NSString *)stringForObjectValue:(id)object { return [object isKindOfClass:NSMeasurement.class] ? [self stringFromMeasurement:object] : nil; }
- (id)copyWithZone:(NSZone *)zone {
    NSMeasurementFormatter *copy=[[[self class] allocWithZone:zone] init];
    copy.locale=_locale; copy.numberFormatter=_numberFormatter; copy.unitOptions=_unitOptions; copy.unitStyle=_unitStyle;
    return copy;
}
- (instancetype)initWithCoder:(NSCoder *)c {
    if ((self=[self init])) {
        self.unitStyle=[c decodeIntegerForKey:@"unitStyle"];self.unitOptions=[c decodeIntegerForKey:@"unitOptions"];
        self.locale=[c decodeObjectOfClass:NSLocale.class forKey:@"locale"];
        NSNumberFormatter *number=[c decodeObjectOfClass:NSNumberFormatter.class forKey:@"numberFormatter"];
        if(number)self.numberFormatter=number;
    }
    return self;
}
- (void)encodeWithCoder:(NSCoder *)c {
    [c encodeInteger:_unitStyle forKey:@"unitStyle"];[c encodeInteger:_unitOptions forKey:@"unitOptions"];
    [c encodeObject:_locale forKey:@"locale"];
    if([_numberFormatter conformsToProtocol:@protocol(NSCoding)])[c encodeObject:_numberFormatter forKey:@"numberFormatter"];
}
- (void)dealloc {[_locale release];[_numberFormatter release];[super dealloc];}
@end
