/* SPDX-License-Identifier: MIT -- keyed locale identifiers use the existing ICU locale implementation. */
#import <Foundation/Foundation.h>
#include <stdio.h>
#include <stdlib.h>
#define CHECK(v) do {if(!(v)){fprintf(stderr,"locale-archive:%d:%s\n",__LINE__,#v);abort();}}while(0)
static NSUInteger checks;
static NSDictionary *ref(NSUInteger index){return @{@"CF$UID":@(index)};}
static NSData *archive(id identifier,BOOL present){
    NSMutableDictionary *record=[NSMutableDictionary dictionaryWithDictionary:@{@"$class":ref(2)}];
    if(present)record[@"NS.identifier"]=ref(3);
    return [NSPropertyListSerialization dataWithPropertyList:@{@"$archiver":@"NSKeyedArchiver",@"$version":@100000,
        @"$objects":@[@"$null",record,@{@"$classname":@"NSLocale",@"$classes":@[@"NSLocale",@"NSObject"]},identifier?:@"unused"],
        @"$top":@{@"root":ref(1)}} format:NSPropertyListXMLFormat_v1_0 options:0 error:NULL];
}
static NSLocale *decode(NSString *identifier,NSString *expected){
    NSError *error=nil;NSLocale *locale=[NSKeyedUnarchiver unarchivedObjectOfClass:NSLocale.class fromData:archive(identifier,YES) error:&error];
    CHECK(locale&&!error&&[locale isKindOfClass:NSLocale.class]);if(![locale.localeIdentifier isEqual:expected])fprintf(stderr,"localeinput=%s expected=%s got=%s\n",identifier.UTF8String,expected.UTF8String,locale.localeIdentifier.UTF8String);CHECK([locale.localeIdentifier isEqual:expected]);
    NSLocale *direct=[NSLocale localeWithLocaleIdentifier:identifier];CHECK([locale isEqual:direct]&&locale.hash==direct.hash);++checks;return locale;
}
static void bad(id value,BOOL present){
    NSError *error=nil;id result=[NSKeyedUnarchiver unarchivedObjectOfClass:NSLocale.class fromData:archive(value,present) error:&error];
    CHECK(!result&&error.code==4864);++checks;
}
@interface UnkeyedLocaleCoder : NSCoder @end
@implementation UnkeyedLocaleCoder @end
int main(int argc,char **argv){@autoreleasepool{
    NSLocale *empty=decode(@"",@"");CHECK(empty.localeIdentifier.length==0&&[empty isEqual:NSLocale.systemLocale]);++checks;
    CHECK([[NSLocale canonicalLocaleIdentifierFromString:@""]isEqual:@""]&&NSLocale.systemLocale.localeIdentifier.length==0);++checks;
    NSLocale *english=decode(@"en_US",@"en_US");CHECK([english.languageCode isEqual:@"en"]&&[english.countryCode isEqual:@"US"]);++checks;
    NSLocale *german=decode(@"de-DE",@"de_DE");CHECK([german.languageCode isEqual:@"de"]&&[german.countryCode isEqual:@"DE"]);++checks;
    CHECK([[english objectForKey:NSLocaleDecimalSeparator] isEqual:@"."]&&[[german objectForKey:NSLocaleDecimalSeparator] isEqual:@","]);++checks;
    NSLocale *chinese=decode(@"zh_Hant_TW",@"zh_Hant_TW");CHECK([[chinese objectForKey:NSLocaleScriptCode] isEqual:@"Hant"]&&[chinese.countryCode isEqual:@"TW"]);++checks;
    NSNumberFormatter *formatter=[NSNumberFormatter new];formatter.locale=german;formatter.numberStyle=NSNumberFormatterDecimalStyle;
    formatter.minimumFractionDigits=1;formatter.maximumFractionDigits=1;CHECK([[formatter stringFromNumber:@12.5]isEqual:@"12,5"]);[formatter release];++checks;
    NSLocale *copy=[german copy];CHECK(copy==german&&[copy.localeIdentifier isEqual:@"de_DE"]);[copy release];++checks;
    bad(@17,YES);bad([NSData data],YES);bad(@"unused",NO);
    NSError *error=nil;CHECK(![NSKeyedUnarchiver unarchivedObjectOfClass:NSString.class fromData:archive(@"en_US",YES) error:&error]&&error);++checks;
    @try{NSLocale *n=[[NSLocale alloc]initWithCoder:[[[UnkeyedLocaleCoder alloc]init]autorelease]];[n release];CHECK(NO);}
    @catch(NSException *e){CHECK([e.name isEqual:NSInvalidUnarchiveOperationException]);++checks;}
    if(argc==2){
        NSLocale *original=[NSKeyedUnarchiver unarchiveObjectWithFile:[NSString stringWithUTF8String:argv[1]]];
        CHECK([original isKindOfClass:NSLocale.class]&&[original.localeIdentifier isEqual:@""]);++checks;
    }
    if(getenv("MINE_TEST_DIAGNOSTIC"))printf("locale-archive:checks=%lu\n",(unsigned long)checks);
    puts("locale-archive:exact empty identifiers canonical ICU fields formatter secure malformed archives");
}return 0;}
