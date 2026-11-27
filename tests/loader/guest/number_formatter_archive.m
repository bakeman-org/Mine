/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <Foundation/Foundation.h>
#import "../../../src/frameworks/Foundation/MineArchive.h"
static NSMutableArray *objects;
static id dictionaryClass,formatterClass;
static id ref(NSUInteger n){return @{@"CF$UID":@(n)};}
static id append(id value){id result=ref(objects.count);[objects addObject:value];return result;}
static id encode(id value){
    if([value isKindOfClass:NSDictionary.class]){
        NSMutableArray *keys=[NSMutableArray array],*values=[NSMutableArray array];
        for(NSString *key in value){[keys addObject:encode(key)];[values addObject:encode(value[key])];}
        return append(@{@"$class":dictionaryClass,@"NS.keys":keys,@"NS.objects":values});
    }
    return append(value);
}
static NSData *archive(NSDictionary *attributes){
    objects=[NSMutableArray arrayWithObject:@"$null"];
    dictionaryClass=append(@{@"$classname":@"NSDictionary",@"$classes":@[@"NSDictionary",@"NSObject"]});
    formatterClass=append(@{@"$classname":@"NSNumberFormatter",@"$classes":@[@"NSNumberFormatter",@"NSFormatter",@"NSObject"]});
    // The simultaneous legacy fields deliberately disagree with the modern
    // dictionary. Modern defaults and attributes must remain authoritative.
    id formatter=append(@{@"$class":formatterClass,@"NS.attributes":encode(attributes),
        @"NS.localized":@YES,@"NS.min":encode(@-100),@"NS.max":encode(@1000),
        @"NS.positiveformat":encode(@"0"),@"NS.negativeformat":encode(@"-0"),
        @"NS.decimal":encode(@","),@"NS.thousand":encode(@"."),@"NS.hasthousands":@NO,@"NS.allowsfloats":@NO});
    return [NSPropertyListSerialization dataWithPropertyList:@{@"$archiver":@"NSKeyedArchiver",@"$version":@100000,@"$objects":objects,@"$top":@{@"root":formatter}}
        format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
}
static void originalOpen(NSString *path){
    NSKeyedUnarchiver *u=[[[NSKeyedUnarchiver alloc] initForReadingWithData:[NSData dataWithContentsOfFile:path]] autorelease];
    const NSUInteger indexes[]={342,906,954};const double low[]={1,-10000,0},high[]={60,10000,100};
    for(unsigned i=0;i<3;i++){
        NSNumberFormatter *f=[u mineDecodeReference:ref(indexes[i])];CHECK([f isKindOfClass:NSNumberFormatter.class]);
        CHECK(f.minimum.doubleValue==low[i] && f.maximum.doubleValue==high[i] && f.allowsFloats);
        CHECK([f numberFromString:[@(low[i]) stringValue]] && [f numberFromString:[@(high[i]) stringValue]]);
        CHECK(![f numberFromString:[@(low[i]-1) stringValue]] && ![f numberFromString:[@(high[i]+1) stringValue]]);
        CHECK([f numberFromString:@"24.25"].doubleValue==24.25);
        if(i==0)CHECK([[f stringFromNumber:@24] isEqual:@"24.0"] && f.minimumFractionDigits==1 && f.maximumFractionDigits==1);
        if(i==1)CHECK([f numberFromString:@"-0.125"].doubleValue==-.125);
        fprintf(stderr,"original-open formatter=%lu range=%g..%g style=%lu formatted=%s\n",(unsigned long)indexes[i],low[i],high[i],(unsigned long)f.numberStyle,[f stringFromNumber:@24.25].UTF8String);
    }
    [u finishDecoding];
}
int main(int argc,char **argv){@autoreleasepool{
    if(argc==2){originalOpen([NSString stringWithUTF8String:argv[1]]);puts("number-formatter-original-open:three archived formatters format parse bounds");return 0;}
    NSDictionary *attributes=@{@"formatterBehavior":@1040,@"numberStyle":@1,
        @"positiveFormat":@"#,##0.00",@"negativeFormat":@"(#,##0.00)",
        @"minimumFractionDigits":@2,@"maximumFractionDigits":@2,@"minimumIntegerDigits":@1,@"maximumIntegerDigits":@2000000000,
        @"groupingSize":@3,@"secondaryGroupingSize":@0,@"usesGroupingSeparator":@YES,@"roundingMode":@4,
        @"alwaysShowsDecimalSeparator":@NO,@"formatWidth":@0,@"paddingPosition":@0,@"lenient":@NO,
        @"minimum":@1,@"maximum":@60,@"allowsFloats":@YES,@"generatesDecimalNumbers":@YES,
        @"decimalSeparator":@".",@"groupingSeparator":@",",@"nilSymbol":@"empty",@"zeroSymbol":@"zero",
        @"notANumberSymbol":@"not-number",@"positiveInfinitySymbol":@"+infinity",@"negativeInfinitySymbol":@"-infinity"};
    NSNumberFormatter *f=[NSKeyedUnarchiver unarchiveObjectWithData:archive(attributes)];
    CHECK(f.numberStyle==NSNumberFormatterDecimalStyle && f.minimum.doubleValue==1 && f.maximum.doubleValue==60 && f.allowsFloats);
    CHECK(f.usesGroupingSeparator && f.groupingSize==3 && f.roundingMode==NSNumberFormatterRoundHalfEven);
    CHECK(f.minimumFractionDigits==2 && f.maximumFractionDigits==2 && f.minimumIntegerDigits==1);
    CHECK([[f stringFromNumber:[NSDecimalNumber decimalNumberWithString:@"1234.5"]] isEqual:@"1,234.50"]);
    CHECK([[f stringFromNumber:[NSDecimalNumber decimalNumberWithString:@"-12.345"]] isEqual:@"(12.34)"]);
    CHECK([[f stringFromNumber:nil] isEqual:@"empty"] && [[f stringForObjectValue:nil] isEqual:@"empty"]);
    CHECK([[f stringFromNumber:@0] isEqual:@"zero"]);
    CHECK([[f stringFromNumber:@(__builtin_nan(""))] isEqual:@"not-number"]);
    CHECK([[f stringFromNumber:@(__builtin_inf())] isEqual:@"+infinity"] && [[f stringFromNumber:@(-__builtin_inf())] isEqual:@"-infinity"]);
    NSNumber *parsed=[f numberFromString:@"24.25"];
    CHECK([parsed isKindOfClass:NSDecimalNumber.class] && [parsed.stringValue isEqual:@"24.25"]);
    CHECK(![f numberFromString:@"0.99"] && ![f numberFromString:@"60.01"] && ![f numberFromString:@"24.25x"]);
    id out=@1;NSString *error=nil;CHECK(![f getObjectValue:&out forString:@"61" errorDescription:&error] && !out && error.length);
    NSNumberFormatter *copy=[[f copy] autorelease];CHECK(copy.minimum.doubleValue==1 && copy.maximum.doubleValue==60 && copy.allowsFloats);
    copy.maximum=@2000;CHECK([copy numberFromString:@"1,234.50"].doubleValue==1234.5 && ![f numberFromString:@"1,234.50"]);
    copy.allowsFloats=NO;CHECK([copy numberFromString:@"24"].intValue==24 && ![copy numberFromString:@"24.0"] && f.allowsFloats);
    CHECK([[copy stringFromNumber:@0] isEqual:@"zero"]);
}puts("number-formatter-archive:modern nib fields ICU patterns symbols bounds integer parsing and copy");return 0;}
