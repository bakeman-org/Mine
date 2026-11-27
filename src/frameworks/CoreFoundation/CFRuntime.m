/* SPDX-License-Identifier: MIT -- true ObjC classes reuse Mine CFGetTypeID/CFRetain/CFRelease. */
#import <Foundation/Foundation.h>
#import <CoreFoundation/CFRuntime.h>
#import "CFPrivate.h"
#import <objc/runtime.h>
#include <limits.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <stdio.h>
typedef struct Registration {Class cls;CFRuntimeClass callbacks;struct Registration *next;} Registration;
static Registration *registrations;
static pthread_mutex_t registryLock=PTHREAD_MUTEX_INITIALIZER;
static unsigned long nextClass;
static Registration *lookup(CFTypeID type) {
 pthread_mutex_lock(&registryLock);
 Registration *entry=registrations;
 while(entry&&(CFTypeID)entry->cls!=type)entry=entry->next;
 pthread_mutex_unlock(&registryLock);return entry;
}
@interface MineCFRuntimeObject:NSObject {uint64_t _cfinfoa;}
@end
@implementation MineCFRuntimeObject
- (void)dealloc {
 Registration *entry=lookup((CFTypeID)object_getClass(self));
 if(entry&&entry->callbacks.finalize)entry->callbacks.finalize((CFTypeRef)self);
 [super dealloc];
}
- (BOOL)isEqual:(id)other {
 if(self==other)return YES;
 if(!other||object_getClass(self)!=object_getClass(other))return NO;
 Registration *entry=lookup((CFTypeID)object_getClass(self));
 return entry&&entry->callbacks.equal ? entry->callbacks.equal((CFTypeRef)self,(CFTypeRef)other):NO;
}
- (NSUInteger)hash {
 Registration *entry=lookup((CFTypeID)object_getClass(self));
 return entry&&entry->callbacks.hash ? entry->callbacks.hash((CFTypeRef)self):(NSUInteger)self;
}
- (NSString *)description {
 Registration *entry=lookup((CFTypeID)object_getClass(self));
 CFStringRef result=NULL;
 if(entry&&entry->callbacks.copyDebugDesc)result=entry->callbacks.copyDebugDesc((CFTypeRef)self);
 else if(entry&&entry->callbacks.copyFormattingDesc)result=entry->callbacks.copyFormattingDesc((CFTypeRef)self,NULL);
 if(result)return [(id)result autorelease];
 return [NSString stringWithFormat:@"<%s: %p>",entry?entry->callbacks.className:"CFRuntime",self];
}
@end
CFTypeID _CFRuntimeRegisterClass(const CFRuntimeClass *descriptor) {
 if(!descriptor||descriptor->version!=0||!descriptor->className||descriptor->refcount||descriptor->reclaim||descriptor->requiredAlignment>8)return 0;
 if(class_getInstanceSize(MineCFRuntimeObject.class)!=sizeof(CFRuntimeBase))abort();
 Registration *entry=calloc(1,sizeof(*entry));if(!entry)return 0;
 entry->callbacks=*descriptor;entry->callbacks.className=strdup(descriptor->className);
 if(!entry->callbacks.className){free(entry);return 0;}
 pthread_mutex_lock(&registryLock);
 char name[96];snprintf(name,sizeof(name),"MineCFRuntime_%lu",++nextClass);
 entry->cls=objc_allocateClassPair(MineCFRuntimeObject.class,name,0);
 if(!entry->cls){pthread_mutex_unlock(&registryLock);free((void*)entry->callbacks.className);free(entry);return 0;}
 objc_registerClassPair(entry->cls);entry->next=registrations;registrations=entry;
 pthread_mutex_unlock(&registryLock);return (CFTypeID)entry->cls;
}
const CFRuntimeClass *_CFRuntimeGetClassWithTypeID(CFTypeID type) {
 Registration *entry=lookup(type);return entry?&entry->callbacks:NULL;
}
CFTypeRef _CFRuntimeCreateInstance(CFAllocatorRef allocator,CFTypeID type,CFIndex extraBytes,unsigned char *category) {
 (void)category;
 if(!mineCFSystemAllocator(allocator)||extraBytes<0||
    (unsigned long)extraBytes>SIZE_MAX-sizeof(CFRuntimeBase))return NULL;
 Registration *entry=lookup(type);if(!entry)return NULL;
 size_t bytes=sizeof(CFRuntimeBase)+(size_t)extraBytes;
 void *storage=CFAllocatorAllocate(allocator,(CFIndex)bytes,0);
 if(!storage)return NULL;
 memset(storage,0,bytes);
 // Construct normally, then select the raw-isa representation while unpublished.
 // objc_constructInstance may choose packed isa; no retain/weak/association exists yet.
 id result=objc_constructInstance(entry->cls,storage);
 if(!result){CFAllocatorDeallocate(allocator,storage);return NULL;}
 ((CFRuntimeBase*)storage)->_cfisa=(uintptr_t)entry->cls;
 if(result&&entry->callbacks.init)entry->callbacks.init((CFTypeRef)result);
 return (CFTypeRef)result;
}
CFHashCode CFHash(CFTypeRef object) {return object?[(id)object hash]:0;}
CFStringRef CFCopyDescription(CFTypeRef object) {return (CFStringRef)[[(id)object description]copy];}

// Compute's network debugger uses the same real NSMutableData bridge as Mine CFData.
#import <CoreFoundation/CFData.h>
static char mutableDataCapacityKey;
CFMutableDataRef CFDataCreateMutable(CFAllocatorRef allocator,CFIndex capacity) {
 if(!mineCFSystemAllocator(allocator)||capacity<0)return NULL;
 NSMutableData *data=[[NSMutableData alloc]initWithCapacity:(NSUInteger)capacity];
 if(data&&capacity)objc_setAssociatedObject(data,&mutableDataCapacityKey,[NSNumber numberWithLong:capacity],OBJC_ASSOCIATION_RETAIN);
 return (CFMutableDataRef)data;
}
static void checkMutableDataLength(CFMutableDataRef value,CFIndex length) {
 NSNumber *capacity=objc_getAssociatedObject((id)value,&mutableDataCapacityKey);
 if(length<0||(capacity&&length>capacity.longValue))
  [[NSException exceptionWithName:NSInvalidArgumentException reason:@"Mutable CFData capacity exceeded" userInfo:nil]raise];
}
void CFDataSetLength(CFMutableDataRef value,CFIndex length) {
 checkMutableDataLength(value,length);
 [(NSMutableData*)value setLength:(NSUInteger)length];
}
void CFDataAppendBytes(CFMutableDataRef value,const UInt8 *bytes,CFIndex count) {
 NSUInteger length=[(NSMutableData*)value length];
 if(count<0 || (count&&!bytes) || length>(NSUInteger)LONG_MAX-(NSUInteger)count)
  [[NSException exceptionWithName:NSInvalidArgumentException reason:@"Invalid CFData append" userInfo:nil]raise];
 checkMutableDataLength(value,(CFIndex)length+count);
 if(count) [(NSMutableData*)value appendBytes:bytes length:(NSUInteger)count];
}
UInt8 *CFDataGetMutableBytePtr(CFMutableDataRef value) {return [(NSMutableData*)value mutableBytes];}
#import <CoreFoundation/CFURL.h>
CFURLRef CFURLCreateWithBytes(CFAllocatorRef allocator,const UInt8 *bytes,CFIndex length,CFStringEncoding encoding,CFURLRef base) {
 CFStringRef text=CFStringCreateWithBytes(allocator,bytes,length,encoding,0);
 if(!text)return NULL;
 NSURL *url=[[NSURL alloc]initWithString:(id)text relativeToURL:(id)base];CFRelease(text);return (CFURLRef)url;
}
CFTypeRef CFAutorelease(CFTypeRef value) {return (CFTypeRef)[(id)value autorelease];}
static char mutableStringMaximumKey;
CFMutableStringRef CFStringCreateMutable(CFAllocatorRef allocator,CFIndex capacity) {
 if(!mineCFSystemAllocator(allocator)||capacity<0)return NULL;
 NSMutableString *value=[[NSMutableString alloc]initWithCapacity:(NSUInteger)capacity];
 if(value&&capacity)objc_setAssociatedObject(value,&mutableStringMaximumKey,[NSNumber numberWithLong:capacity],OBJC_ASSOCIATION_RETAIN);
 return (CFMutableStringRef)value;
}
void CFStringReplace(CFMutableStringRef value, CFRange range, CFStringRef replacement) {
    CFIndex length = CFStringGetLength((CFStringRef)value);
    if (range.location < 0 || range.length < 0 || range.location > length || range.length > length - range.location)
        [[NSException exceptionWithName:NSRangeException reason:@"CFString replacement range out of bounds" userInfo:nil] raise];
    NSNumber *maximum = objc_getAssociatedObject((id)value, &mutableStringMaximumKey);
    if (maximum && CFStringGetLength(replacement) > maximum.longValue - (length - range.length))
        [[NSException exceptionWithName:NSInvalidArgumentException reason:@"Mutable CFString maximum length exceeded" userInfo:nil] raise];
    [(NSMutableString *)value replaceCharactersInRange:NSMakeRange(range.location, range.length) withString:(id)replacement];
}
void CFStringAppendCString(CFMutableStringRef value,const char *bytes,CFStringEncoding encoding) {
    if (!bytes) return;
    CFStringRef text = CFStringCreateWithCString(NULL, bytes, encoding);
    if (text) {
        @try { CFStringAppend(value, text); } @finally { CFRelease(text); }
    }
}

// ELF object-format hash used by binary clients of CFHashBytes.
CFHashCode CFHashBytes(UInt8 *bytes, CFIndex length) {
    uint32_t hash=0;
    for (CFIndex i=0; i<length; ++i) {
        hash=(hash<<4)+bytes[i];
        uint32_t high=hash & 0xf0000000u;
        hash=(hash^(high>>24)) & ~high;
    }
    return hash;
}
