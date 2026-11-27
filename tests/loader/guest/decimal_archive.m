/* SPDX-License-Identifier: MIT -- exact keyed decimal mantissa decoding. */
#import <Foundation/Foundation.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#define CHECK(v) do { if(!(v)){fprintf(stderr,"decimal-archive:%d:%s\n",__LINE__,#v);abort();} } while(0)
static NSUInteger checks;
static NSDictionary *ref(NSUInteger n) {return @{@"CF$UID":@(n)};}
static NSData *archive(NSDictionary *fields,NSString *name) {
    NSMutableDictionary *record=[NSMutableDictionary dictionaryWithDictionary:fields];record[@"$class"]=ref(2);
    return [NSPropertyListSerialization dataWithPropertyList:@{@"$archiver":@"NSKeyedArchiver",@"$version":@100000,
        @"$objects":@[@"$null",record,@{@"$classname":name,@"$classes":@[name,@"NSDecimalNumber",@"NSNumber",@"NSValue",@"NSObject"]}],
        @"$top":@{@"root":ref(1)}} format:NSPropertyListXMLFormat_v1_0 options:0 error:NULL];
}
static NSMutableDictionary *fields(const uint16_t words[8],NSInteger length,NSInteger exponent,BOOL neg,NSInteger order) {
    uint8_t bytes[16];for(NSUInteger i=0;i<8;++i){
        bytes[2*i]=order==2?(words[i]>>8):words[i];bytes[2*i+1]=order==2?words[i]:(words[i]>>8);
    }
    return [NSMutableDictionary dictionaryWithDictionary:@{@"NS.mantissa":[NSData dataWithBytes:bytes length:16],
        @"NS.exponent":@(exponent),@"NS.length":@(length),@"NS.negative":@(neg),@"NS.compact":@NO,@"NS.mantissa.bo":@(order)}];
}
static NSDecimalNumber *decode(NSDictionary *record,NSString *name) {
    NSError *error=nil;NSDecimalNumber *n=[NSKeyedUnarchiver unarchivedObjectOfClass:NSDecimalNumber.class
        fromData:archive(record,name) error:&error];CHECK(n&&!error&&[n isKindOfClass:NSDecimalNumber.class]);return n;
}
static void value(const uint16_t words[8],NSInteger length,NSInteger exponent,BOOL neg,NSString *expected) {
    for(NSInteger order=1;order<=2;++order)for(NSString *name in @[@"NSDecimalNumber",@"NSDecimalNumberPlaceholder"]){
        NSDecimalNumber *n=decode(fields(words,length,exponent,neg,order),name);CHECK([n.stringValue isEqual:expected]);
        NSDecimal a=n.decimalValue,b=[NSDecimalNumber decimalNumberWithString:expected].decimalValue;
        CHECK(NSDecimalCompare(&a,&b)==NSOrderedSame);++checks;
    }
}
static void bad(NSDictionary *record) {
    NSError *error=nil;id n=[NSKeyedUnarchiver unarchivedObjectOfClass:NSDecimalNumber.class
        fromData:archive(record,@"NSDecimalNumberPlaceholder") error:&error];CHECK(!n&&error.code==4864);++checks;
}
@interface DecimalOverride : NSDecimalNumber @end
@implementation DecimalOverride @end
int main(int argc,char **argv) {@autoreleasepool {
    const uint16_t zero[8]={},one[8]={1},five[8]={5},eight[8]={8},wide[8]={65535,65535,65535,65535,65535,65535,65535,65535};
    const uint16_t distinct[8]={0x1234,0x5678,0x9abc,0xdef0,0x1111,0x2222,0x3333,0x4444};
    value(five,1,1,NO,@"50");value(eight,1,0,NO,@"8");value(zero,0,0,NO,@"0");value(one,1,2,NO,@"100");
    value(wide,8,0,NO,@"340282366920938463463374607431768211455");
    value(wide,8,-2,YES,@"-3402823669209384634633746074317682114.55");
    value(distinct,8,0,NO,@"90741618353844396520553790200146825780");
    char tiny[131];tiny[0]='0';tiny[1]='.';memset(tiny+2,'0',127);tiny[129]='1';tiny[130]=0;
    value(one,1,-128,NO,[NSString stringWithUTF8String:tiny]);
    char large[130];large[0]='-';large[1]='1';memset(large+2,'0',127);large[129]=0;
    value(one,1,127,YES,[NSString stringWithUTF8String:large]);
    value(zero,0,0,YES,@"NaN");
    const uint16_t fifty[8]={50};
    for(NSNumber *compact in @[@NO,@YES]){
        NSMutableDictionary *record=fields(fifty,1,0,NO,1);record[@"NS.compact"]=compact;
        NSDecimal n=decode(record,@"NSDecimalNumber").decimalValue;
        CHECK(n._exponent==1&&n._length==1&&n._mantissa[0]==5&&n._isCompact);++checks;
    }
    NSMutableDictionary *record;

    for(NSNumber *length in @[@(-1),@9,@16]){record=fields(one,1,0,NO,1);record[@"NS.length"]=length;bad(record);}
    for(NSNumber *exponent in @[@(-129),@128]){record=fields(one,1,0,NO,1);record[@"NS.exponent"]=exponent;bad(record);}
    for(NSUInteger size=15;size<=17;size+=2){record=fields(one,1,0,NO,1);uint8_t bytes[17]={1};record[@"NS.mantissa"]=[NSData dataWithBytes:bytes length:size];bad(record);}
    record=fields(one,1,0,NO,1);[record removeObjectForKey:@"NS.mantissa"];bad(record);
    record=fields(one,1,0,NO,1);record[@"NS.mantissa"]=@"not bytes";bad(record);
    record=fields(one,1,0,NO,1);record[@"NS.length"]=@"not a number";bad(record);
    for(NSNumber *order in @[@0,@3]){record=fields(one,1,0,NO,1);record[@"NS.mantissa.bo"]=order;bad(record);}
    record=fields(one,1,0,NO,1);[record removeObjectForKey:@"NS.mantissa.bo"];bad(record);
    NSError *error=nil;CHECK(![NSKeyedUnarchiver unarchivedObjectOfClass:NSString.class
        fromData:archive(fields(one,1,0,NO,1),@"NSDecimalNumberPlaceholder") error:&error]&&error);++checks;
    [NSKeyedUnarchiver setClass:DecimalOverride.class forClassName:@"NSDecimalNumberPlaceholder"];
    CHECK([decode(fields(one,1,0,NO,1),@"NSDecimalNumberPlaceholder") isKindOfClass:DecimalOverride.class]);
    [NSKeyedUnarchiver setClass:Nil forClassName:@"NSDecimalNumberPlaceholder"];++checks;
    NSMutableDictionary *minimum=fields(zero,0,0,NO,1),*maximum=fields(eight,1,0,NO,2);
    minimum[@"$class"]=ref(1);maximum[@"$class"]=ref(1);
    NSData *bounded=[NSPropertyListSerialization dataWithPropertyList:@{@"$archiver":@"NSKeyedArchiver",@"$version":@100000,
        @"$objects":@[@"$null",@{@"$classname":@"NSDecimalNumberPlaceholder",@"$classes":@[@"NSDecimalNumberPlaceholder",@"NSDecimalNumber",@"NSNumber",@"NSObject"]},
            minimum,maximum,@{@"$classname":@"NSNumberFormatter",@"$classes":@[@"NSNumberFormatter",@"NSObject"]},
            @{@"$class":ref(4),@"NS.min":ref(2),@"NS.max":ref(3),@"NS.allowsfloats":@YES}],@"$top":@{@"root":ref(5)}}
        format:NSPropertyListXMLFormat_v1_0 options:0 error:NULL];
    NSNumberFormatter *f=[NSKeyedUnarchiver unarchiveObjectWithData:bounded];
    CHECK([f.minimum isKindOfClass:NSDecimalNumber.class]&&[f.maximum isKindOfClass:NSDecimalNumber.class]);
    CHECK([f.minimum.stringValue isEqual:@"0"]&&[f.maximum.stringValue isEqual:@"8"]);++checks;
    if(argc==2){
        NSData *data=[NSData dataWithContentsOfFile:[NSString stringWithUTF8String:argv[1]]];
        NSArray *values=[NSKeyedUnarchiver unarchiveObjectWithData:data];CHECK(values.count==4);
        NSArray *expected=@[@"50",@"8",@"0",@"100"];
        for(NSUInteger i=0;i<4;++i){CHECK([values[i] isKindOfClass:NSDecimalNumber.class]);CHECK([[values[i] stringValue] isEqual:expected[i]]);++checks;}

    }
    if(getenv("MINE_TEST_DIAGNOSTIC"))printf("decimal-archive:checks=%lu\n",(unsigned long)checks);
    puts("decimal-archive:exact limbs endian exponent sign compact secure alias malformed data");
}return 0;}
