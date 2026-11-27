/* SPDX-License-Identifier: MIT -- own allocation/data/lifetime fixture. */
#import <Foundation/Foundation.h>
#include <CoreFoundation/CoreFoundation.h>
#include <CoreFoundation/CFRuntime.h>
#include <malloc/malloc.h>
#include <malloc/stack_logging.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
static unsigned checks,failed,finalized,deallocations;
static const void *watched;
#define CHECK(x) do{checks++;if(!(x)){failed++;fprintf(stderr,"line%d %s\n",__LINE__,#x);}}while(0)
static void logAllocation(uint32_t type,uintptr_t zone,uintptr_t arg2,uintptr_t arg3,uintptr_t result,uint32_t skip){
    (void)zone;(void)arg3;(void)result;(void)skip;
    if((type&stack_logging_type_dealloc) && arg2==(uintptr_t)watched)deallocations++;
}
static void finalize(CFTypeRef object){(void)object;finalized++;}
int main(void){@autoreleasepool{
    CFAllocatorRef allocators[]={kCFAllocatorMalloc,kCFAllocatorMallocZone};
    CHECK(allocators[0] && allocators[1] && allocators[0]!=allocators[1]);
    CHECK(CFAllocatorGetDefault()==kCFAllocatorSystemDefault);
    CFRuntimeClass cls={0};cls.className="Mine own allocator lifetime fixture";cls.finalize=finalize;
    CFTypeID type=_CFRuntimeRegisterClass(&cls);CHECK(type!=0);
    malloc_logger_t *prior=malloc_logger;malloc_logger=logAllocation;
    for(unsigned i=0;i<2;i++){
        CFAllocatorRef a=allocators[i];
        CHECK(CFGetTypeID(a)==CFAllocatorGetTypeID());CHECK(CFRetain(a)==a);CFRelease(a);
        CHECK(CFAllocatorAllocate(a,-1,0)==NULL && CFAllocatorAllocate(a,0,0)==NULL);
        CHECK(CFAllocatorGetPreferredSizeForSize(a,37,0)>=37);
        unsigned char *bytes=CFAllocatorAllocate(a,37,0);CHECK(bytes!=NULL);
        if(!bytes)return 2;memset(bytes,0x5a,37);
        bytes=CFAllocatorReallocate(a,bytes,97,0);CHECK(bytes!=NULL);if(!bytes)return 2;
        for(unsigned j=0;j<37;j++)CHECK(bytes[j]==0x5a);
        CHECK(!CFAllocatorReallocate(a,bytes,-1,0) && bytes[0]==0x5a);
        watched=bytes;deallocations=0;CHECK(!CFAllocatorReallocate(a,bytes,0,0));CHECK(deallocations==1);watched=NULL;
        bytes=CFAllocatorReallocate(a,NULL,12,0);CHECK(bytes!=NULL);CFAllocatorDeallocate(a,bytes);
        CFDataRef data=CFDataCreate(a,(const UInt8 *)"abc",3);CHECK(data && CFDataGetLength(data)==3);CFRelease(data);
        CFMutableDataRef mutable=CFDataCreateMutable(a,8);CHECK(mutable!=NULL);CFDataSetLength(mutable,4);memcpy(CFDataGetMutableBytePtr(mutable),"data",4);CHECK(!memcmp(CFDataGetBytePtr(mutable),"data",4));CFRelease(mutable);
        CFMutableStringRef text=CFStringCreateMutable(a,8);CHECK(text!=NULL);CFStringAppendCString(text,"text",kCFStringEncodingUTF8);CHECK(CFEqual(text,CFSTR("text")));CFRelease(text);
        id object=(id)_CFRuntimeCreateInstance(a,type,8,NULL);CHECK(object!=nil);__weak id weak=object;unsigned before=finalized;CFRelease((CFTypeRef)object);CHECK(!weak && finalized==before+1);
        char *owned=CFAllocatorAllocate(a,6,0);memcpy(owned,"owned",6);watched=owned;deallocations=0;
        CFStringRef string=CFStringCreateWithCStringNoCopy(a,owned,kCFStringEncodingUTF8,a);CHECK(string && CFEqual(string,CFSTR("owned")));CHECK(deallocations==1);watched=NULL;CFRelease(string);
        UniChar *units=CFAllocatorAllocate(a,2*sizeof(UniChar),0);units[0]='o';units[1]='k';watched=units;deallocations=0;
        string=CFStringCreateWithCharactersNoCopy(a,units,2,a);CHECK(string && CFEqual(string,CFSTR("ok")));CHECK(deallocations==1);watched=NULL;CFRelease(string);
        owned=CFAllocatorAllocate(a,5,0);memcpy(owned,"keep",5);watched=owned;deallocations=0;
        string=CFStringCreateWithCStringNoCopy(a,owned,kCFStringEncodingUTF8,kCFAllocatorNull);CHECK(string && !deallocations && !strcmp(owned,"keep"));CFRelease(string);CHECK(!deallocations);CFAllocatorDeallocate(a,owned);watched=NULL;
    }
    malloc_logger=prior;
    char *keep=malloc(4);memcpy(keep,"ok",3);CFAllocatorDeallocate(kCFAllocatorNull,keep);CHECK(!strcmp(keep,"ok"));free(keep);
    CFAllocatorRef unknown=(CFAllocatorRef)(uintptr_t)0x12345;
    CHECK(!CFAllocatorAllocate(unknown,8,0));CHECK(!_CFRuntimeCreateInstance(unknown,type,0,NULL));CHECK(!CFDataCreate(unknown,NULL,0));
    CHECK(CFGetTypeID(kCFErrorDescriptionKey)==CFStringGetTypeID() && CFEqual(kCFErrorDescriptionKey,CFSTR("NSDescription")));
    CHECK(!CFEqual(kCFErrorDescriptionKey,(CFStringRef)NSLocalizedDescriptionKey));
    NSError *error=[[NSError alloc]initWithDomain:@"Mine own error fixture" code:17 userInfo:@{(id)kCFErrorDescriptionKey:@"diagnostic",NSLocalizedDescriptionKey:@"localized"}];
    CHECK(CFGetTypeID(error)==CFErrorGetTypeID());CHECK([error.userInfo[(id)kCFErrorDescriptionKey]isEqual:@"diagnostic"]);CHECK([error.localizedDescription isEqual:@"localized"]);
    NSDictionary *info=[error.userInfo copy];CFRelease((CFTypeRef)error);CHECK([info[@"NSDescription"]isEqual:@"diagnostic"]);[info release];
    printf("CF malloc allocator/error key: checks=%u failed=%u finalizers=%u\n",checks,failed,finalized);return failed?1:0;
}}
