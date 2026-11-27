/* SPDX-License-Identifier: MIT */
#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
static int checks;
#define CHECK(x) do { ++checks; if(!(x)){fprintf(stderr,"check %d line %d: %s\n",checks,__LINE__,#x);exit(1);} }while(0)
#define RAW(n) ((const void *)(uintptr_t)(n))
typedef struct { int id; } Key;
typedef struct { int id,refs; } Value;
static int keyHolds,keyDrops,valueHolds,valueDrops,equals,allocatorErrors;
static void checkAllocator(CFAllocatorRef allocator){if(allocator!=CFAllocatorGetDefault())++allocatorErrors;}
static const void *holdKey(CFAllocatorRef a,const void *p){checkAllocator(a);Key *copy=malloc(sizeof(*copy));*copy=*(const Key *)p;++keyHolds;return copy;}
static void dropKey(CFAllocatorRef a,const void *p){checkAllocator(a);++keyDrops;free((void *)p);}
static const void *holdValue(CFAllocatorRef a,const void *p){checkAllocator(a);++valueHolds;++((Value *)p)->refs;return p;}
static void dropValue(CFAllocatorRef a,const void *p){checkAllocator(a);++valueDrops;--((Value *)p)->refs;}
static Boolean equalKey(const void *a,const void *b){++equals;return ((Key *)a)->id==((Key *)b)->id;}
static Boolean equalValue(const void *a,const void *b){return ((Value *)a)->id==((Value *)b)->id;}
static CFHashCode hashKey(const void *a){return ((Key *)a)->id;}
static CFDictionaryKeyCallBacks keys(void){return (CFDictionaryKeyCallBacks){0,holdKey,dropKey,NULL,equalKey,hashKey};}
static CFDictionaryValueCallBacks values(void){return (CFDictionaryValueCallBacks){0,holdValue,dropValue,NULL,equalValue};}
static void raw(void){
 CFMutableDictionaryRef d=CFDictionaryCreateMutable(NULL,0,NULL,NULL);CHECK(d);
 CFDictionaryAddValue(d,RAW(1),RAW(9));CFDictionaryAddValue(d,RAW(2),NULL);CFDictionaryAddValue(d,NULL,RAW(7));
 CHECK(CFDictionaryGetCount(d)==3);CHECK(CFDictionaryGetValue(d,RAW(1))==RAW(9));CHECK(CFDictionaryGetValue(d,NULL)==RAW(7));
 const void *out=RAW(88);CHECK(CFDictionaryGetValueIfPresent(d,RAW(2),&out)&&out==NULL);
 CHECK(CFDictionaryGetValueIfPresent(d,RAW(2),NULL));CHECK(!CFDictionaryGetValueIfPresent(d,RAW(3),NULL));
 CFDictionaryAddValue(d,RAW(1),RAW(10));CHECK(CFDictionaryGetValue(d,RAW(1))==RAW(9));
 CFDictionarySetValue(d,RAW(1),RAW(11));CHECK(CFDictionaryGetValue(d,RAW(1))==RAW(11));
 const void *ks[3],*vs[3];CFDictionaryGetKeysAndValues(d,ks,vs);int seen=0;
 for(int i=0;i<3;i++){CHECK(CFDictionaryGetValueIfPresent(d,ks[i],&out));CHECK(out==vs[i]);if(ks[i]==RAW(1))seen|=1;if(ks[i]==RAW(2))seen|=2;if(ks[i]==NULL)seen|=4;}CHECK(seen==7);
 memset(ks,0xff,sizeof ks);memset(vs,0xff,sizeof vs);CFDictionaryGetKeysAndValues(d,ks,NULL);CFDictionaryGetKeysAndValues(d,NULL,vs);CFDictionaryGetKeysAndValues(d,NULL,NULL);
 CHECK(CFDictionaryGetValue(d,ks[0])==vs[0]);
 CFDictionaryRef copy=CFDictionaryCreateCopy(NULL,d);CHECK(copy&&CFDictionaryGetCount(copy)==3);CHECK(CFDictionaryGetValueIfPresent(copy,RAW(2),&out)&&!out);
 CFMutableDictionaryRef m=CFDictionaryCreateMutableCopy(NULL,0,d);CHECK(m&&CFDictionaryGetCount(m)==3);
 CFDictionaryRemoveValue(m,RAW(2));CHECK(CFDictionaryGetCount(m)==2&&CFDictionaryGetCount(d)==3);
 BOOL threw=NO;@try{CFDictionarySetValue((CFMutableDictionaryRef)copy,RAW(1),RAW(10));}@catch(NSException *e){threw=YES;}CHECK(threw);
 CFDictionaryRemoveValue(m,RAW(77));CHECK(CFDictionaryGetCount(m)==2);CFDictionaryRemoveAllValues(m);CHECK(!CFDictionaryGetCount(m));
 CFRelease(m);CFRelease(copy);CFRelease(d);
 const void *oneKey[]={RAW(44)},*oneValue[]={RAW(55)};d=(CFMutableDictionaryRef)CFDictionaryCreate(NULL,oneKey,oneValue,1,NULL,NULL);CHECK(d&&CFDictionaryGetValue(d,RAW(44))==RAW(55));
 threw=NO;@try{CFDictionaryAddValue(d,RAW(66),RAW(77));}@catch(NSException *e){threw=YES;}CHECK(threw);CFRelease(d);
}
static void callbacks(void){
 Key k={1},equalK={1},otherK={2};Value v={10,0},replacement={20,0},ignored={30,0},equalReplacement={20,0};
 CFDictionaryKeyCallBacks key=keys();CFDictionaryValueCallBacks value=values();
 CFMutableDictionaryRef d=CFDictionaryCreateMutable(NULL,1,&key,&value);CHECK(d);memset(&key,0,sizeof key);memset(&value,0,sizeof value);
 CFDictionaryAddValue(d,&k,&v);CHECK(keyHolds==1&&valueHolds==1&&v.refs==1);
 const void *storedKey,*storedValue;CFDictionaryGetKeysAndValues(d,&storedKey,&storedValue);CHECK(storedKey!=&k&&((Key *)storedKey)->id==1&&storedValue==&v);
 CFDictionaryAddValue(d,&equalK,&ignored);CHECK(keyHolds==1&&valueHolds==1&&keyDrops==0&&valueDrops==0&&ignored.refs==0);CHECK(CFDictionaryGetCount(d)==1&&CFDictionaryGetValue(d,&equalK)==&v);
 CFDictionarySetValue(d,&equalK,&replacement);CHECK(keyHolds==1&&keyDrops==0&&valueHolds==2&&valueDrops==1&&v.refs==0&&replacement.refs==1);
 const void *preserved;CFDictionaryGetKeysAndValues(d,&preserved,NULL);CHECK(preserved==storedKey);
 CFDictionarySetValue(d,&otherK,&v);CHECK(keyHolds==2&&valueHolds==3&&CFDictionaryGetCount(d)==2);
 CFDictionaryRef copy=CFDictionaryCreateCopy(NULL,d);CFMutableDictionaryRef m=CFDictionaryCreateMutableCopy(NULL,0,d);
 CHECK(copy&&m&&keyHolds==6&&valueHolds==7&&replacement.refs==3&&v.refs==3);
 CFDictionaryRemoveValue(d,&equalK);CHECK(keyDrops==1&&valueDrops==2&&replacement.refs==2);
 CFDictionaryRemoveAllValues(d);CHECK(keyDrops==2&&valueDrops==3&&v.refs==2&&CFDictionaryGetCount(d)==0);
 CFRelease(d);CHECK(keyDrops==2&&valueDrops==3);
 CFDictionaryKeyCallBacks anotherKey=keys();CFDictionaryValueCallBacks anotherValue=values();
 CFMutableDictionaryRef different=CFDictionaryCreateMutable(NULL,0,&anotherKey,&anotherValue);CFDictionarySetValue(different,&equalK,&equalReplacement);CFDictionarySetValue(different,&otherK,&v);
 CHECK([(NSDictionary *)copy isEqualToDictionary:(NSDictionary *)different]);equalReplacement.id=999;CHECK(![(NSDictionary *)copy isEqualToDictionary:(NSDictionary *)different]);equalReplacement.id=20;
 CFRelease(different);CFRelease(copy);CFRelease(m);CHECK(keyHolds==keyDrops&&valueHolds==valueDrops&&v.refs==0&&replacement.refs==0&&equalReplacement.refs==0);CHECK(equals>0&&allocatorErrors==0);
 // A key-retain callback may return a distinct copied key, and equality—not
 // pointer identity—must subsequently address it. Table storage is copied.
 CHECK(ignored.refs==0);
}
static int died;
@interface Lifetime : NSObject @end
@implementation Lifetime
- (void)dealloc{++died;[super dealloc];}
@end
static void objects(void){
 CFMutableDictionaryRef d=CFDictionaryCreateMutable(NULL,0,&kCFTypeDictionaryKeyCallBacks,&kCFTypeDictionaryValueCallBacks);CHECK(d);
 Lifetime *life=[Lifetime new];CFDictionaryAddValue(d,CFSTR("life"),life);[life release];CHECK(died==0);
 CFDictionarySetValue(d,CFSTR("two"),@2);NSMutableDictionary *ns=(NSMutableDictionary *)d;CHECK(ns.count==2&&[ns[@"two"] isEqual:@2]);@autoreleasepool{CHECK(ns.allKeys.count==2&&ns.allValues.count==2);}
 NSUInteger n=0;for(id key in ns){CHECK([ns objectForKey:key]!=nil);++n;}CHECK(n==2);
 __block NSUInteger visits=0;[ns enumerateKeysAndObjectsUsingBlock:^(id key,id object,BOOL *stop){(void)stop;CHECK([ns objectForKey:key]==object);++visits;}];CHECK(visits==2);
 id copied=[ns copy],changed=[ns mutableCopy];CHECK([copied isEqual:ns]);[changed setObject:@3 forKey:@"three"];CHECK([changed count]==3&&ns.count==2);
 [ns setObject:@4 forKey:@"two"];CHECK([CFDictionaryGetValue(d,CFSTR("two")) isEqual:@4]);[ns removeObjectForKey:@"two"];CHECK(CFDictionaryGetCount(d)==1);
 [copied release];[changed release];CHECK(died==0);CFDictionaryRemoveAllValues(d);CHECK(died==1);CFRelease(d);
 NSDictionary *ordinary=@{@"A":@1,@"B":@2};CHECK(CFDictionaryGetCount((CFDictionaryRef)ordinary)==2);const void *v=NULL;CHECK(CFDictionaryGetValueIfPresent((CFDictionaryRef)ordinary,CFSTR("B"),&v)&&[(id)v isEqual:@2]);
 const void *k[2],*a[2];CFDictionaryGetKeysAndValues((CFDictionaryRef)ordinary,k,a);CHECK([ordinary objectForKey:(id)k[0]]==(id)a[0]);
 CFDictionaryRef copy=CFDictionaryCreateCopy(NULL,(CFDictionaryRef)ordinary);CHECK([(id)copy isEqual:ordinary]);CFMutableDictionaryRef mutable=CFDictionaryCreateMutableCopy(NULL,1,(CFDictionaryRef)ordinary);CFDictionaryAddValue(mutable,CFSTR("A"),@9);CHECK([(id)CFDictionaryGetValue(mutable,CFSTR("A")) isEqual:@1]);CFDictionarySetValue(mutable,CFSTR("A"),@8);CHECK([(id)CFDictionaryGetValue(mutable,CFSTR("A")) isEqual:@8]);CFRelease(mutable);CFRelease(copy);
 const void *immutableKeys[]={CFSTR("named")},*immutableValues[]={@42};CFDictionaryRef immutable=CFDictionaryCreate(NULL,immutableKeys,immutableValues,1,&kCFTypeDictionaryKeyCallBacks,&kCFTypeDictionaryValueCallBacks);CHECK([(id)CFDictionaryGetValue(immutable,CFSTR("named")) isEqual:@42]);
 NSData *plist=[NSPropertyListSerialization dataWithPropertyList:(id)immutable format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];CHECK(plist);NSDictionary *roundtrip=[NSPropertyListSerialization propertyListWithData:plist options:0 format:NULL error:NULL];CHECK([roundtrip isEqual:(id)immutable]);CFRelease(immutable);
 NSMutableDictionary *plain=[NSMutableDictionary dictionaryWithDictionary:ordinary];CFDictionarySetValue((CFMutableDictionaryRef)plain,CFSTR("C"),@3);CFDictionaryAddValue((CFMutableDictionaryRef)plain,CFSTR("C"),@4);CHECK([plain[@"C"] isEqual:@3]);CFDictionaryRemoveValue((CFMutableDictionaryRef)plain,CFSTR("C"));CHECK(!plain[@"C"]);
}
static void validation(void){
 CFDictionaryKeyCallBacks k=keys();CFDictionaryValueCallBacks v=values();k.version=1;CHECK(!CFDictionaryCreateMutable(NULL,0,&k,&v));k.version=0;v.version=1;CHECK(!CFDictionaryCreateMutable(NULL,0,&k,&v));CHECK(!CFDictionaryCreateMutable(NULL,-1,NULL,NULL));CHECK(!CFDictionaryCreateMutable(kCFAllocatorNull,0,NULL,NULL));
 CHECK(!CFDictionaryCreate(NULL,NULL,NULL,1,NULL,NULL));CHECK(!CFDictionaryCreate(NULL,NULL,NULL,-1,NULL,NULL));CHECK(!CFDictionaryCreateCopy(NULL,NULL));CHECK(!CFDictionaryCreateMutableCopy(NULL,-1,(CFDictionaryRef)@{}));
 CFDictionaryRef empty=CFDictionaryCreate(kCFAllocatorSystemDefault,NULL,NULL,0,NULL,NULL);CHECK(empty&&CFDictionaryGetCount(empty)==0);CFRelease(empty);
}
int main(void){@autoreleasepool{raw();callbacks();objects();validation();printf("cf-dictionary: %d checks; raw/custom ownership, copies and Foundation interoperability passed\n",checks);}return 0;}
