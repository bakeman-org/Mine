/* SPDX-License-Identifier: MIT -- native-oracle-backed legacy number-format archive behavior. */
#import <AppKit/AppKit.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
#define CHECK(v) do{if(!(v)){fprintf(stderr,"legacy-formatter:%d:%s\n",__LINE__,#v);abort();}}while(0)
@interface NSKeyedUnarchiver (LegacyReference)
- (id)mineDecodeReference:(id)reference;
@end
static NSMutableArray *objects,*rows;
static id arrays,dicts,attributed,locales,formatters;
static NSUInteger checks;
static NSDictionary *ref(NSUInteger n){return @{@"CF$UID":@(n)};}
static id add(id object){[objects addObject:object];return ref(objects.count-1);}
static id type(NSString *name){return add(@{@"$classname":name,@"$classes":@[name,@"NSObject"]});}
static id encode(id value){
    if([value isKindOfClass:NSDictionary.class]){
        NSMutableArray *keys=[NSMutableArray array],*values=[NSMutableArray array];
        for(id key in value){[keys addObject:encode(key)];[values addObject:encode(value[key])];}
        return add(@{@"$class":dicts,@"NS.keys":keys,@"NS.objects":values});
    }
    if([value isKindOfClass:NSAttributedString.class])return add(@{@"$class":attributed,@"NSString":encode([value string]),@"NSAttributes":encode([value attributesAtIndex:0 effectiveRange:NULL])});
    if([value isKindOfClass:NSLocale.class])return add(@{@"$class":locales,@"NS.identifier":encode([value localeIdentifier])});
    return add(value);
}
static NSNumberFormatter *model(NSNumberFormatterBehavior behavior,NSAttributedString *zero){
    objects=[NSMutableArray arrayWithObject:@"$null"];arrays=type(@"NSArray");dicts=type(@"NSDictionary");attributed=type(@"NSAttributedString");locales=type(@"NSLocale");formatters=type(@"NSNumberFormatter");
    NSMutableDictionary *state=[NSMutableDictionary dictionaryWithDictionary:@{@"formatterBehavior":@(behavior),@"positiveFormat":@"0%",@"negativeFormat":@"-0%",@"allowsFloats":@YES,@"locale":[NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"]}];
    if(zero)state[@"attributedStringForZero"]=zero;
    id root=add(@{@"$class":formatters,@"NS.attributes":encode(state)});
    NSData *data=[NSPropertyListSerialization dataWithPropertyList:@{@"$archiver":@"NSKeyedArchiver",@"$version":@100000,@"$objects":objects,@"$top":@{@"root":root}} format:NSPropertyListXMLFormat_v1_0 options:0 error:NULL];
    return [NSKeyedUnarchiver unarchiveObjectWithData:data];
}
// The native authored oracle uses precisely this public construction order.
static NSNumberFormatter *constructed(NSNumberFormatterBehavior behavior){
    NSNumberFormatter *f=[[[NSNumberFormatter alloc]init]autorelease];
    f.locale=[NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    f.formatterBehavior=behavior;
    f.positiveFormat=@"0%";
    f.negativeFormat=@"-0%";
    return f;
}
static void matrix(NSNumberFormatter *f,NSString *kind,BOOL legacy,BOOL bounded,BOOL numeric){
    NSArray *inputs=@[@0,@.5,@1,@50,@100],*legacyStrings=numeric?@[@"0",@"1",@"1",@"50",@"100"]:@[@"0%",@"1%",@"1%",@"50%",@"100%"];
    if(legacy&&!bounded&&!numeric)legacyStrings=@[@"0",@"1%",@"1%",@"50%",@"100%"];
    NSArray *modernStrings=@[@"0%",@"50%",@"100%",@"5000%",@"10000%"];
    for(NSUInteger i=0;i<inputs.count;++i){NSString *s=[f stringFromNumber:inputs[i]];CHECK([s isEqual:(legacy?legacyStrings:modernStrings)[i]]);CHECK([[f stringForObjectValue:inputs[i]]isEqual:s]);++checks;
        [rows addObject:@{@"kind":kind,@"phase":@"output",@"input":inputs[i],@"stringFromNumber":s,@"stringForObjectValue":s}];}
    NSArray *text=@[@"0%",@"1%",@"50%",@"100%",@"10000%",@"0.5",@"50"];
    for(NSUInteger i=0;i<text.count;++i){NSNumber *n=[f numberFromString:text[i]];BOOL allowed=!(numeric&&i<5)&&!(bounded&&((i==4)||(numeric&&i==6)))&&(legacy||i<5);
        if(allowed){double expected=i==0?0:i==1?1:i==2?50:i==3?100:i==4?10000:i==5?.5:50;if(!legacy)expected/=100;CHECK(n&&fabs(n.doubleValue-expected)<1e-12);}else CHECK(!n);++checks;
        [rows addObject:@{@"kind":kind,@"phase":@"parse",@"input":text[i],@"number":n?:NSNull.null,@"double":n?:NSNull.null}];}
}
int main(int argc,char **argv){@autoreleasepool{
    rows=[NSMutableArray array];
    NSNumberFormatter *legacy=constructed(1000),*modern=constructed(1040);
    CHECK(legacy.formatterBehavior==1000&&modern.formatterBehavior==1040&&legacy.zeroSymbol==nil&&modern.zeroSymbol==nil);++checks;
    CHECK([legacy.positiveFormat isEqual:@"0%"]&&[legacy.negativeFormat isEqual:@"-0%"]&&[legacy.format isEqual:@"0%;0;-0%"]);++checks;
    CHECK([modern.positiveFormat isEqual:@"0%"]&&[modern.negativeFormat isEqual:@"-0%"]&&[modern.format isEqual:@"0%;0%;-0%"]);++checks;
    // Do not assert the native default attributedStringForZero getter: the
    // oracle only measured output/format, not that getter's default object.
    matrix(legacy,@"authored-behavior1000",YES,NO,NO);matrix(modern,@"authored-behavior1040",NO,NO,NO);
    NSNumberFormatter *archivedLegacy=model(1000,nil),*archivedModern=model(1040,nil);
    CHECK([archivedLegacy.format isEqual:legacy.format]&&[archivedModern.format isEqual:modern.format]);++checks;
    matrix(archivedLegacy,@"archive-equivalent-behavior1000",YES,NO,NO);matrix(archivedModern,@"archive-equivalent-behavior1040",NO,NO,NO);
    NSAttributedString *marked=[[[NSAttributedString alloc]initWithString:@"marked-zero" attributes:@{@"ProbeMarker":@"retained"}]autorelease];
    NSNumberFormatter *explicitZero=model(1000,marked);
    CHECK([[explicitZero stringFromNumber:@0]isEqual:@"marked-zero"]&&[explicitZero.format isEqual:@"0%;marked-zero;-0%"]&&explicitZero.zeroSymbol==nil);++checks;
    CHECK([[explicitZero.attributedStringForZero attribute:@"ProbeMarker" atIndex:0 effectiveRange:NULL]isEqual:@"retained"]);++checks;
    NSNumberFormatter *markedCopy=[[explicitZero copy]autorelease];CHECK([markedCopy.attributedStringForZero isEqual:marked]&&[[markedCopy stringFromNumber:@0]isEqual:@"marked-zero"]);++checks;
    NSNumberFormatter *copy=[[legacy copy]autorelease];CHECK(copy.formatterBehavior==1000&&[copy.format isEqual:legacy.format]&&copy.zeroSymbol==nil);++checks;
    CHECK([[copy stringFromNumber:@0]isEqual:@"0"]);++checks;
    copy.formatterBehavior=1040;CHECK([[copy stringFromNumber:@100]isEqual:@"10000%"]&&[[legacy stringFromNumber:@100]isEqual:@"100%"]);CHECK(fabs([copy numberFromString:@"50%"].doubleValue-.5)<1e-12);++checks;
    copy.formatterBehavior=1000;CHECK([[copy stringFromNumber:@100]isEqual:@"100%"]&&[copy numberFromString:@"50%"].intValue==50);++checks;
    // Three-part format's middle section is its independent zero string;
    // changing a positive or negative pattern must retain that legacy zero.
    NSNumberFormatter *three=constructed(1000);three.format=@"0%;empty;-0%";
    CHECK([[three stringFromNumber:@0]isEqual:@"empty"]&&three.zeroSymbol==nil);++checks;
    CHECK([[three stringFromNumber:@1]isEqual:@"1%"]&&[[three stringFromNumber:@-1]isEqual:@"-1%"]);++checks;
    three.positiveFormat=@"0.0%";three.negativeFormat=@"(0.0%)";
    CHECK([three.format isEqual:@"0.0%;empty;(0.0%)"]&&[[three stringFromNumber:@0]isEqual:@"empty"]&&[[three stringFromNumber:@-1]isEqual:@"(1.0%)"]);++checks;
    NSNumberFormatter *threeCopy=[[three copy]autorelease];CHECK([threeCopy.format isEqual:three.format]&&[[threeCopy stringFromNumber:@0]isEqual:@"empty"]);++checks;
    three.attributedStringForZero=marked;CHECK([[three stringFromNumber:@0]isEqual:@"marked-zero"]&&three.zeroSymbol==nil);++checks;
    NSNumberFormatter *modernThree=constructed(1040);modernThree.format=@"0%;empty;-0%";
    CHECK([[modernThree stringFromNumber:@0]isEqual:@"empty"]&&modernThree.zeroSymbol==nil&&[[modernThree stringFromNumber:@1]isEqual:@"100%"]);++checks;
    // No other owner retains this dynamic format when the self-alias setter
    // replaces the formatter's pattern: its argument must remain alive.
    NSNumberFormatter *alias=constructed(1000);
    NSString *dynamic=[[NSString alloc]initWithFormat:@"%@%@",@"0",@"%"];
    alias.format=dynamic;[dynamic release];alias.positiveFormat=alias.format;
    CHECK([alias.positiveFormat isEqual:@"0%"]&&[[alias stringFromNumber:@0]isEqual:@"0"]&&[[alias stringFromNumber:@1]isEqual:@"1%"]);++checks;
    NSNumberFormatter *percent=[[[NSNumberFormatter alloc]init]autorelease];percent.locale=[NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];percent.numberStyle=NSNumberFormatterPercentStyle;percent.usesGroupingSeparator=NO;
    CHECK(percent.formatterBehavior==1040&&[[percent stringFromNumber:@100]isEqual:@"10000%"]);++checks;
    if(argc>=2){NSKeyedUnarchiver *u=[[[NSKeyedUnarchiver alloc]initForReadingWithData:[NSData dataWithContentsOfFile:[NSString stringWithUTF8String:argv[1]]]]autorelease];NSUInteger ids[]={50,518,1156};
        for(NSUInteger i=0;i<3;++i){NSNumberFormatter *f=[u mineDecodeReference:ref(ids[i])];CHECK([f isKindOfClass:NSNumberFormatter.class]&&f.formatterBehavior==1000&&f.zeroSymbol==nil);CHECK([f.locale.localeIdentifier isEqual:@""]);CHECK([f.attributedStringForZero.string isEqual:i==1?@"0":@"0%"]);CHECK([f.positiveFormat isEqual:i==1?@"0":@"0%"]&&[f.negativeFormat isEqual:i==1?@"":@"-0%"]&&[f.format isEqual:i==1?@"0;0;":@"0%;0%;-0%"]);++checks;matrix(f,[NSString stringWithFormat:@"original-UID%lu",(unsigned long)ids[i]],YES,YES,i==1);NSNumberFormatter *c=[[f copy]autorelease];CHECK([[c stringFromNumber:@100]isEqual:[f stringFromNumber:@100]]&&[c.attributedStringForZero isEqual:f.attributedStringForZero]);++checks;}
        [u finishDecoding];}
    if(argc>=3&&!strcmp(argv[2],"--json"))for(NSDictionary *row in rows){NSData *d=[NSJSONSerialization dataWithJSONObject:row options:0 error:NULL];fwrite(d.bytes,1,d.length,stdout);putchar('\n');}
    else{if(getenv("MINE_TEST_DIAGNOSTIC"))printf("legacy-formatter:checks=%lu\n",(unsigned long)checks);puts("legacy-formatter:1000 default zero positive negative format archive copy parse;1040 percent unchanged");}
}return 0;}
