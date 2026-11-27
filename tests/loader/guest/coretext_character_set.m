/* SPDX-License-Identifier: MIT -- real CF/CT charset and collection semantics. */
#import <Foundation/Foundation.h>
#include <CoreText/CoreText.h>
#include <CoreFoundation/CoreFoundation.h>
#include <mine/font_data_abi.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
static unsigned checks;
#define CHECK(x) do{checks++;if(!(x)){fprintf(stderr,"charset:%d %s\n",__LINE__,#x);abort();}}while(0)
static CFArrayRef matches(CTFontDescriptorRef d,id option) {
 CFDictionaryRef opts=option?(CFDictionaryRef)@{(id)kCTFontCollectionRemoveDuplicatesOption:option}:NULL;
 CTFontCollectionRef c=CTFontCollectionCreateWithFontDescriptors((CFArrayRef)@[(id)d,(id)d,(id)d],opts);CHECK(c);CFArrayRef result=CTFontCollectionCreateMatchingFontDescriptors(c);CFRelease(c);return result;
}
static void collection(const char *path){
 CFArrayRef all=CTFontManagerCreateFontDescriptorsFromURL((CFURLRef)[NSURL fileURLWithPath:[NSString stringWithUTF8String:path]]);CHECK(all&&CFArrayGetCount(all)>0);CTFontDescriptorRef d=(CTFontDescriptorRef)CFArrayGetValueAtIndex(all,0);
 CFArrayRef no=matches(d,@0),yes=matches(d,@1),none=matches(d,nil);CHECK(no&&yes&&none);CHECK(CFArrayGetCount(yes)==1);CHECK(CFArrayGetCount(no)==3);CHECK(CFArrayGetCount(none)==3);CFRelease(no);CFRelease(yes);CFRelease(none);
 // libass uses raw CF dictionaries/arrays and a retained CFNumber option.
 int one=1;CFNumberRef flag=CFNumberCreate(NULL,kCFNumberIntType,&one);const void *key=kCTFontCollectionRemoveDuplicatesOption,*value=flag;CFDictionaryRef options=CFDictionaryCreate(NULL,&key,&value,1,NULL,NULL);
 const void *q[]={d,d,d};CFArrayRef raw=CFArrayCreate(NULL,q,3,NULL);CTFontCollectionRef c=CTFontCollectionCreateWithFontDescriptors(raw,options);CHECK(c);CFArrayRef result=CTFontCollectionCreateMatchingFontDescriptors(c);CHECK(result&&CFArrayGetCount(result)==1);CFRelease(result);CFRelease(c);CFRelease(raw);CFRelease(options);CFRelease(flag);CFRelease(all);
}
static void coverage(const char *path){
 CFArrayRef all=CTFontManagerCreateFontDescriptorsFromURL((CFURLRef)[NSURL fileURLWithPath:[NSString stringWithUTF8String:path]]);CHECK(all&&CFArrayGetCount(all)>0);CTFontDescriptorRef d=(CTFontDescriptorRef)CFArrayGetValueAtIndex(all,0);
 CFCharacterSetRef set=(CFCharacterSetRef)CTFontDescriptorCopyAttribute(d,kCTFontCharacterSetAttribute);CHECK(set);CHECK([(id)set isKindOfClass:NSCharacterSet.class]);CHECK(![(id)set isKindOfClass:NSMutableCharacterSet.class]);CHECK(CFCharacterSetIsLongCharacterMember(set,'A'));CHECK(!CFCharacterSetIsLongCharacterMember(set,0x110000));CHECK(!CFCharacterSetIsLongCharacterMember(set,0xd800));CHECK(!CFCharacterSetIsLongCharacterMember(set,0xffffffff));
 uint64_t font=mine_font_open_file(path,0,12);CHECK(font);int32_t count=mine_font_cmap_ranges(font,NULL,0);CHECK(count>0);struct mine_font_cmap_range *ranges=malloc((size_t)count*sizeof(*ranges));CHECK(ranges);CHECK(mine_font_cmap_ranges(font,ranges,count)==count);
 for(int32_t n=0;n<count;n++){
  uint32_t c[4]={ranges[n].first,ranges[n].first+ranges[n].length-1,ranges[n].first?ranges[n].first-1:0,ranges[n].first+ranges[n].length},glyph[4];CHECK(!mine_font_map_scalars(font,c,4,glyph));
  for(unsigned j=0;j<4;j++)CHECK(CFCharacterSetIsLongCharacterMember(set,c[j])==(glyph[j]!=0));
 }
 // A complete scalar sample includes supplementary planes, gaps and invalids.
 for(uint32_t c=0;c<=0x110000;c+=101){uint32_t g;CHECK(!mine_font_map_scalars(font,&c,1,&g));CHECK(CFCharacterSetIsLongCharacterMember(set,c)==(g!=0));}
 free(ranges);mine_font_close(font);CFRelease(all);CHECK(CFCharacterSetIsLongCharacterMember(set,'A'));
 NSMutableCharacterSet *changed=[(id)set mutableCopy];[changed removeCharactersInRange:NSMakeRange('A',1)];CHECK(!CFCharacterSetIsLongCharacterMember((CFCharacterSetRef)changed,'A'));CHECK(CFCharacterSetIsLongCharacterMember(set,'A'));[changed formIntersectionWithCharacterSet:[NSCharacterSet characterSetWithRange:NSMakeRange(0,128)]];CHECK(![changed hasMemberInPlane:1]);[changed release];CFRelease(set);
 // A user-specified subset is immutable and independent of later mutation.
 NSMutableCharacterSet *subset=[[NSMutableCharacterSet alloc]init];[subset addCharactersInRange:NSMakeRange('A',1)];CTFontDescriptorRef restricted=CTFontDescriptorCreateWithAttributes((CFDictionaryRef)@{(id)kCTFontCharacterSetAttribute:subset});[subset removeCharactersInRange:NSMakeRange('A',1)];CFCharacterSetRef restrictedSet=(CFCharacterSetRef)CTFontDescriptorCopyAttribute(restricted,kCTFontCharacterSetAttribute);CFRelease(restricted);[subset release];CHECK(restrictedSet);CHECK(CFCharacterSetIsLongCharacterMember(restrictedSet,'A'));CHECK(!CFCharacterSetIsLongCharacterMember(restrictedSet,'B'));CFRelease(restrictedSet);
 // Memory-backed graphics fonts keep genuine coverage after all input owners die.
 NSData *data=[NSData dataWithContentsOfFile:[NSString stringWithUTF8String:path]];CGDataProviderRef provider=CGDataProviderCreateWithData(NULL,data.bytes,data.length,NULL);CHECK(provider);CGFontRef graphics=CGFontCreateWithDataProvider(provider);CGDataProviderRelease(provider);CHECK(graphics);CTFontRef ct=CTFontCreateWithGraphicsFont(graphics,12,NULL,NULL);CGFontRelease(graphics);CHECK(ct);CTFontDescriptorRef memory=NULL;CGFontRef back=CTFontCopyGraphicsFont(ct,&memory);CHECK(back);CGFontRelease(back);CFRelease(ct);CHECK(memory);CFCharacterSetRef memorySet=(CFCharacterSetRef)CTFontDescriptorCopyAttribute(memory,kCTFontCharacterSetAttribute);CFRelease(memory);CHECK(memorySet);CHECK(CFCharacterSetIsLongCharacterMember(memorySet,'A'));CFRelease(memorySet);
}
int main(int argc,char **argv){if(argc<2)return 77;@try{@autoreleasepool{NSCharacterSet *all=[NSCharacterSet characterSetWithRange:NSMakeRange(0x1f600,1)];CHECK(CFCharacterSetIsLongCharacterMember((CFCharacterSetRef)all,0x1f600));CHECK(!CFCharacterSetIsLongCharacterMember((CFCharacterSetRef)all,0xf600));CHECK(!CFCharacterSetIsLongCharacterMember(NULL,'A'));CHECK(CFCharacterSetIsLongCharacterMember((CFCharacterSetRef)NSCharacterSet.illegalCharacterSet,0xd800)==[NSCharacterSet.illegalCharacterSet longCharacterIsMember:0xd800]);for(int i=1;i<argc;i++){collection(argv[i]);coverage(argv[i]);}puts("coretext-character-set:real cmap coverage copies lifetime collection duplicates UTF32 and ICU membership");}}@catch(NSException *e){fprintf(stderr,"%s: %s\n",e.name.UTF8String,e.reason.UTF8String);return 1;}return 0;}
