/* SPDX-License-Identifier: MIT */
#import <CoreFoundation/CoreFoundation.h>
#import "CFPrivate.h"
#import <Foundation/NSData.h>
#import <Foundation/NSDictionary.h>
#import <Foundation/NSNumber.h>
#import <Foundation/NSPropertyList.h>
#import <Foundation/NSException.h>
#import <Foundation/NSUUID.h>
#include <objc/runtime.h>
#include <malloc/malloc.h>

CFDataRef CFPropertyListCreateXMLData(CFAllocatorRef allocator,CFPropertyListRef propertyList) {
    return CFPropertyListCreateData(allocator,propertyList,kCFPropertyListXMLFormat_v1_0,0,NULL);
}
Boolean CFPropertyListIsValid(CFPropertyListRef propertyList,CFPropertyListFormat format) {
    return [NSPropertyListSerialization propertyList:(id)propertyList isValidForFormat:(NSPropertyListFormat)format];
}
CFUUIDRef CFUUIDGetConstantUUIDWithBytes(CFAllocatorRef allocator,UInt8 b0,UInt8 b1,UInt8 b2,UInt8 b3,
        UInt8 b4,UInt8 b5,UInt8 b6,UInt8 b7,UInt8 b8,UInt8 b9,UInt8 b10,UInt8 b11,UInt8 b12,UInt8 b13,UInt8 b14,UInt8 b15) {
    if (!mineCFSystemAllocator(allocator)) return NULL;
    UInt8 bytes[] = {b0,b1,b2,b3,b4,b5,b6,b7,b8,b9,b10,b11,b12,b13,b14,b15};
    NSData *key = [NSData dataWithBytes:bytes length:sizeof(bytes)];
    static NSMutableDictionary *constants;
    @synchronized (NSUUID.class) {
        if (!constants) constants = [NSMutableDictionary new];
        NSUUID *value = constants[key];
        if (!value) { value = [[NSUUID alloc] initWithUUIDBytes:bytes]; constants[key] = value; }
        return (CFUUIDRef)value;
    }
}

CFDataRef CFDataCreate(CFAllocatorRef allocator,const UInt8 *bytes,CFIndex count) {
    if(!mineCFSystemAllocator(allocator) || count<0 || (count && !bytes))return NULL;
    return (CFDataRef)[[NSData alloc] initWithBytes:bytes length:count];
}
CFDataRef CFDataCreateWithBytesNoCopy(CFAllocatorRef allocator,const UInt8 *bytes,CFIndex count,CFAllocatorRef bytesDeallocator) {
    if(!mineCFSystemAllocator(allocator) || count<0 || (count && !bytes))return NULL;
    if(!bytesDeallocator || bytesDeallocator==kCFAllocatorNull)
        return (CFDataRef)[[NSData alloc] initWithBytesNoCopy:(void *)bytes length:(NSUInteger)count freeWhenDone:NO];
    if(bytesDeallocator==kCFAllocatorMalloc || bytesDeallocator==kCFAllocatorSystemDefault)
        return (CFDataRef)[[NSData alloc] initWithBytesNoCopy:(void *)bytes length:(NSUInteger)count freeWhenDone:YES];
    if(bytesDeallocator==kCFAllocatorMallocZone)
        return (CFDataRef)[[NSData alloc] initWithBytesNoCopy:(void *)bytes length:(NSUInteger)count
            deallocator:^(void *pointer,NSUInteger length){ (void)length; malloc_zone_free(malloc_default_zone(),pointer); }];
    return NULL;
}
CFDataRef CFDataCreateCopy(CFAllocatorRef allocator, CFDataRef data) {
    if (!mineCFSystemAllocator(allocator) || ![(id)data isKindOfClass:NSData.class]) return NULL;
    return (CFDataRef)[(NSData *)data copy];
}
CFMutableDataRef CFDataCreateMutableCopy(CFAllocatorRef allocator, CFIndex capacity, CFDataRef data) {
    if (![(id)data isKindOfClass:NSData.class] || capacity<0) return NULL;
    CFIndex length = CFDataGetLength(data);
    if (capacity && capacity<length) return NULL;
    CFMutableDataRef copy = CFDataCreateMutable(allocator,capacity);
    if (copy) CFDataAppendBytes(copy,CFDataGetBytePtr(data),length);
    return copy;
}
void CFDataGetBytes(CFDataRef data, CFRange range, UInt8 *buffer) {
    [(NSData *)data getBytes:buffer range:NSMakeRange((NSUInteger)range.location,(NSUInteger)range.length)];
}
const UInt8 *CFDataGetBytePtr(CFDataRef value) { return [(NSData *)value bytes]; }
CFIndex CFDataGetLength(CFDataRef value) { return [(NSData *)value length]; }
Boolean CFBooleanGetValue(CFBooleanRef value) { return [(NSNumber *)value boolValue]; }

#include <stdio.h>
void CFShow(CFTypeRef object) {
    @autoreleasepool {
        CFStringRef description=object?CFCopyDescription(object):NULL;
        const char *text=[(NSString *)description UTF8String];
        fprintf(stderr,"%s\n", text?text:"(null)");
        if(description)CFRelease(description);
    }
}

void CFShowStr(CFStringRef string) {
    if (!string) {
        fputs("(null)\n", stdout);
        return;
    }
    fprintf(stdout, "%s (%ld UTF-16 code units, %s)\n",
            object_getClassName((id)string), CFStringGetLength(string),
            [(id)string isKindOfClass:NSMutableString.class] ? "mutable" : "immutable");
    const UniChar *characters = CFStringGetCharactersPtr(string);
    const char *utf8 = CFStringGetCStringPtr(string, kCFStringEncodingUTF8);
    if (characters) fprintf(stdout, "UTF-16 backing %p\n", (const void *)characters);
    else if (utf8) fprintf(stdout, "UTF-8 backing %p\n", (const void *)utf8);
}
