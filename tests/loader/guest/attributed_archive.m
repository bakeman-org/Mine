/* SPDX-License-Identifier: MIT -- authored keyed attributed-string archive cases. */
#import <AppKit/AppKit.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#define CHECK(x) do { if(!(x)){fprintf(stderr,"attributed-archive:%d:%s\n",__LINE__,#x);abort();} }while(0)
static NSUInteger checks;
static NSDictionary *ref(NSUInteger n){return @{@"CF$UID":@(n)};}
@interface Builder : NSObject
@property(retain) NSMutableArray *objects;
@property(retain) NSMutableDictionary *classes;
- (id)object:(id)value;
- (id)typed:(NSString *)name fields:(NSDictionary *)fields;
- (id)dictionary:(NSDictionary *)references;
- (NSData *)data:(id)root;
@end
@implementation Builder
- (instancetype)init {if((self=[super init])){_objects=[NSMutableArray arrayWithObject:@"$null"].mutableCopy;_classes=[NSMutableDictionary new];}return self;}
- (id)object:(id)value {
 if(!value)return ref(0);
 if([value isKindOfClass:NSDictionary.class]){NSMutableDictionary *d=[NSMutableDictionary dictionary];for(id key in value)d[key]=[self object:value[key]];return [self dictionary:d];}
 if([value isKindOfClass:NSArray.class]){NSMutableArray *a=[NSMutableArray array];for(id x in value)[a addObject:[self object:x]];return [self typed:@"NSArray" fields:@{@"NS.objects":a}];}
 NSUInteger i=_objects.count;[_objects addObject:value];return ref(i);
}
- (id)typed:(NSString *)name fields:(NSDictionary *)fields {
 id c=_classes[name];if(!c){NSUInteger i=_objects.count;c=ref(i);[_objects addObject:@{@"$classname":name,@"$classes":@[name,@"NSObject"]}];_classes[name]=c;}
 NSMutableDictionary *d=[NSMutableDictionary dictionaryWithDictionary:fields];d[@"$class"]=c;NSUInteger i=_objects.count;[_objects addObject:d];return ref(i);
}
- (id)dictionary:(NSDictionary *)references {
 NSMutableArray *keys=[NSMutableArray array],*values=[NSMutableArray array];for(id key in references){[keys addObject:[self object:key]];[values addObject:references[key]];}
 return [self typed:@"NSDictionary" fields:@{@"NS.keys":keys,@"NS.objects":values}];
}
- (NSData *)data:(id)root {return [NSPropertyListSerialization dataWithPropertyList:@{@"$archiver":@"NSKeyedArchiver",@"$version":@100000,@"$objects":_objects,@"$top":@{@"root":root}} format:NSPropertyListXMLFormat_v1_0 options:0 error:NULL];}
- (void)dealloc {[_objects release];[_classes release];[super dealloc];}
@end
static NSData *fixture(NSString *text,id attrs,NSData *info,BOOL mutable) {
 Builder *b=[[[Builder alloc]init]autorelease];NSMutableDictionary *fields=[NSMutableDictionary dictionary];
 if(text)fields[@"NSString"]=[b object:text];if(attrs)fields[@"NSAttributes"]=[b object:attrs];if(info)fields[@"NSAttributeInfo"]=[b object:info];
 return [b data:[b typed:mutable?@"NSMutableAttributedString":@"NSAttributedString" fields:fields]];
}
static id decode(NSData *data){return [NSKeyedUnarchiver unarchiveObjectWithData:data];}
static NSData *bytes(const unsigned char *p,NSUInteger n){return [NSData dataWithBytes:p length:n];}
static void invalid(NSData *data){BOOL failed=NO;@try{decode(data);}@catch(NSException *e){failed=[e.name isEqual:NSInvalidUnarchiveOperationException];}CHECK(failed);++checks;}
static void run(NSAttributedString *s,NSUInteger at,NSRange expected,NSDictionary *attrs){NSRange actual;CHECK([[s attributesAtIndex:at effectiveRange:&actual]isEqual:attrs]);CHECK(NSEqualRanges(actual,expected));++checks;}
static void styled(void) {
 Builder *b=[[[Builder alloc]init]autorelease];
 id font=[b typed:@"NSFont" fields:@{@"NSName":[b object:@".AppleSystemUIFont"],@"NSSize":@11}];
 id big=[b typed:@"NSFont" fields:@{@"NSName":[b object:@".AppleSystemUIFontBold"],@"NSSize":@18}];
 const char rgba[]="1 0.25 0.5 0.75";
 id color=[b typed:@"NSColor" fields:@{@"NSColorSpace":@1,@"NSRGB":[b object:bytes((const unsigned char *)rgba,sizeof(rgba))]}];
 id left=[b typed:@"NSParagraphStyle" fields:@{@"NSAlignment":@0,@"NSLineBreakMode":@2,@"NSAllowsTighteningForTruncation":@YES,@"NSTabStops":ref(0)}];
 id right=[b typed:@"NSMutableParagraphStyle" fields:@{@"NSAlignment":@1,@"NSLineBreakMode":@4,@"NSAllowsTighteningForTruncation":@NO,@"NSTabStops":[b object:@[]]}];
 id a=[b dictionary:@{@"NSFont":font,@"NSOriginalFont":font,@"NSColor":color,@"NSParagraphStyle":left}],
    z=[b dictionary:@{@"NSFont":big,@"NSColor":color,@"NSParagraphStyle":right}];
 unsigned char runs[]={2,0,3,1};id table=[b typed:@"NSArray" fields:@{@"NS.objects":@[a,z]}];
 id root=[b typed:@"NSAttributedString" fields:@{@"NSString":[b object:@"A中B😀"],@"NSAttributes":table,@"NSAttributeInfo":[b object:bytes(runs,4)]}];
 NSAttributedString *s=decode([b data:root]);NSRange range;NSDictionary *first=[s attributesAtIndex:1 effectiveRange:&range];CHECK([s.string isEqual:@"A中B😀"]&&s.length==5&&NSEqualRanges(range,NSMakeRange(0,2)));
 CHECK([first[@"NSFont"]pointSize]==11&&first[@"NSOriginalFont"]==first[@"NSFont"]);
 NSColor *c=first[@"NSColor"];CHECK(c.redComponent==1&&c.greenComponent==.25&&c.blueComponent==.5&&c.alphaComponent==.75);
 NSParagraphStyle *p=first[@"NSParagraphStyle"];
 // tabStops is a public array on macOS (empty when none were archived), never nil.
 CHECK(p.alignment==NSTextAlignmentLeft&&p.lineBreakMode==NSLineBreakByClipping&&p.allowsDefaultTighteningForTruncation&&p.tabStops.count==0);
 NSDictionary *second=[s attributesAtIndex:4 effectiveRange:&range];CHECK([second[@"NSFont"]pointSize]==18&&NSEqualRanges(range,NSMakeRange(2,3))&&second[@"NSColor"]==c);
 NSMutableParagraphStyle *q=second[@"NSParagraphStyle"];CHECK([q isKindOfClass:NSMutableParagraphStyle.class]&&q.alignment==NSTextAlignmentRight&&q.lineBreakMode==NSLineBreakByTruncatingTail&&!q.allowsDefaultTighteningForTruncation&&q.tabStops.count==0);
 NSAttributedString *sub=[s attributedSubstringFromRange:NSMakeRange(1,3)];run(sub,0,NSMakeRange(0,1),first);run(sub,1,NSMakeRange(1,2),second);
 NSParagraphStyle *copy=[q copy];q.alignment=NSTextAlignmentCenter;CHECK(copy.alignment==NSTextAlignmentRight);[copy release];checks+=7;
 Builder *bad=[[[Builder alloc]init]autorelease];invalid([bad data:[bad typed:@"NSParagraphStyle" fields:@{@"NSTabStops":[bad object:@3]}]]);
}
int main(int argc,char **argv){@autoreleasepool{@try{
 for(NSNumber *mutable in @[@NO,@YES]){
  NSAttributedString *empty=decode(fixture(@"",nil,nil,mutable.boolValue));CHECK(empty.length==0&&[empty.string isEqual:@""]);++checks;
  NSDictionary *a=@{@"Tone":@"warm",@"Count":@7};NSAttributedString *one=decode(fixture(@"A😀中Z",a,nil,mutable.boolValue));
  CHECK(one.length==5&&[one.string isEqual:@"A😀中Z"]);run(one,3,NSMakeRange(0,5),a);
  unsigned char data[]={1,0,2,1,2,0};NSAttributedString *multi=decode(fixture(@"A😀中Z",@[a,@{@"Tone":@"cool"}],bytes(data,6),mutable.boolValue));
  CHECK([multi.string isEqual:@"A😀中Z"]);run(multi,0,NSMakeRange(0,1),a);run(multi,1,NSMakeRange(1,2),@{@"Tone":@"cool"});run(multi,4,NSMakeRange(3,2),a);
  NSAttributedString *copy=[multi copy];NSMutableAttributedString *m=[multi mutableCopy];[m setAttributes:@{@"Changed":@YES}range:NSMakeRange(1,2)];CHECK(![m isEqual:copy]);run(copy,1,NSMakeRange(1,2),@{@"Tone":@"cool"});[m release];[copy release];
  if(mutable.boolValue){CHECK([one isKindOfClass:NSMutableAttributedString.class]);[(NSMutableAttributedString *)one replaceCharactersInRange:NSMakeRange(1,2)withString:@"界"];CHECK([one.string isEqual:@"A界中Z"]);run(one,1,NSMakeRange(0,4),a);}
 }
 NSMutableString *longText=[NSMutableString string];for(NSUInteger i=0;i<300;i++)[longText appendString:@"x"];
 unsigned char longData[]={0x82,1,0,0xaa,1,1};NSAttributedString *longRuns=decode(fixture(longText,@[@{@"A":@1},@{@"A":@2}],bytes(longData,6),NO));run(longRuns,129,NSMakeRange(0,130),@{@"A":@1});run(longRuns,130,NSMakeRange(130,170),@{@"A":@2});
 // Adjacent equal dictionaries merge in existing Mine storage without losing characters.
 unsigned char sameData[]={1,0,2,0};run(decode(fixture(@"abc",@[@{@"A":@1}],bytes(sameData,4),NO)),2,NSMakeRange(0,3),@{@"A":@1});
 styled();
 invalid(fixture(nil,@{},nil,NO));invalid(fixture((id)@3,@{},nil,NO));invalid(fixture(@"x",nil,nil,NO));invalid(fixture(@"x",@[],nil,NO));invalid(fixture(@"x",@{@1:@"bad key"},nil,NO));
 unsigned char zero[]={0,0},outside[]={2,0},index[]={1,1},trunc[]={0x80},pair[]={1},trailing[]={1,0,0};unsigned char overflow[12];memset(overflow,0xff,12);
 for(NSData *d in @[bytes(zero,2),bytes(outside,2),bytes(index,2),bytes(trunc,1),bytes(pair,1),bytes(trailing,3),bytes(overflow,12)])invalid(fixture(@"x",@[@{}],d,NO));
 invalid(fixture(@"x",@{},bytes(zero,2),NO));invalid(fixture(@"x",@[@1],bytes(trailing,2),NO));
 NSError *error=nil;NSData *secure=fixture(@"ab",@{@"A":@7},nil,NO);
 NSSet *allowed=[NSSet setWithArray:@[NSAttributedString.class,NSDictionary.class,NSString.class,NSNumber.class]];
 CHECK([NSKeyedUnarchiver unarchivedObjectOfClasses:allowed fromData:secure error:&error]&&!error);++checks;
 error=nil;CHECK(![NSKeyedUnarchiver unarchivedObjectOfClasses:[NSSet setWithObject:NSString.class]fromData:secure error:&error]&&error);++checks;
 if(argc==2){NSArray *values=decode([NSData dataWithContentsOfFile:[NSString stringWithUTF8String:argv[1]]]);CHECK(values.count==9);NSArray *expected=@[@"0%",@"",@"NaN",@"0",@"",@"NaN",@"0%",@"",@"NaN"];
  for(NSUInteger i=0;i<values.count;i++){NSAttributedString *s=values[i];CHECK([s isKindOfClass:NSAttributedString.class]&&[s.string isEqual:expected[i]]);if(i&&s.length)run(s,0,NSMakeRange(0,s.length),@{});++checks;}
  NSAttributedString *s=values[0];NSRange range;NSDictionary *a=[s attributesAtIndex:0 effectiveRange:&range];CHECK(a.count==4&&NSEqualRanges(range,NSMakeRange(0,2)));
  NSFont *font=a[@"NSFont"];CHECK([font isKindOfClass:NSFont.class]&&font.pointSize==11&&a[@"NSOriginalFont"]==font);
  NSColor *color=a[@"NSColor"];CHECK([color isKindOfClass:NSColor.class]&&[color isEqual:NSColor.textColor]);
  NSParagraphStyle *p=a[@"NSParagraphStyle"];CHECK([p isKindOfClass:NSParagraphStyle.class]&&p.alignment==NSTextAlignmentNatural&&p.lineBreakMode==NSLineBreakByClipping&&p.allowsDefaultTighteningForTruncation&&!p.tabStops);
  NSMutableParagraphStyle *mp=[p mutableCopy];mp.lineBreakMode=NSLineBreakByTruncatingTail;mp.alignment=NSTextAlignmentCenter;NSParagraphStyle *pc=[mp copy];CHECK(pc.lineBreakMode==NSLineBreakByTruncatingTail&&pc.alignment==NSTextAlignmentCenter&&pc.allowsDefaultTighteningForTruncation);CHECK(p.alignment==NSTextAlignmentNatural&&p.lineBreakMode==NSLineBreakByClipping);[mp release];[pc release];checks+=4;
 }
 if(getenv("MINE_TEST_DIAGNOSTIC"))printf("attributed-archive:checks=%lu\n",(unsigned long)checks);puts("attributed-archive:keyed unicode mutable styled runs varints copy secure malformed original attributes");
}@catch(NSException *e){fprintf(stderr,"%s: %s\n",e.name.UTF8String,e.reason.UTF8String);return 1;}}return 0;}
