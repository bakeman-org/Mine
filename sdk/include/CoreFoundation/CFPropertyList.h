/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreFoundation/CFData.h>
#include <CoreFoundation/CFError.h>
#include <CoreFoundation/CFStream.h>

typedef CFTypeRef CFPropertyListRef;
typedef CFIndex CFPropertyListFormat;
enum {
    kCFPropertyListOpenStepFormat = 1,
    kCFPropertyListXMLFormat_v1_0 = 100,
    kCFPropertyListBinaryFormat_v1_0 = 200
};
enum {
    kCFPropertyListImmutable = 0,
    kCFPropertyListMutableContainers = 1,
    kCFPropertyListMutableContainersAndLeaves = 2
};
#ifdef __cplusplus
extern "C" {
#endif
CFPropertyListRef CFPropertyListCreateWithData(CFAllocatorRef allocator, CFDataRef data,
                                              CFOptionFlags options, CFPropertyListFormat *format,
                                              CFErrorRef *error);
CFPropertyListRef CFPropertyListCreateFromXMLData(CFAllocatorRef, CFDataRef, CFOptionFlags, CFStringRef *);
CFPropertyListRef CFPropertyListCreateWithStream(CFAllocatorRef, CFReadStreamRef, CFIndex,
                                                CFOptionFlags, CFPropertyListFormat *, CFErrorRef *);
CFIndex CFPropertyListWrite(CFPropertyListRef, CFWriteStreamRef, CFPropertyListFormat, CFOptionFlags, CFErrorRef *);
CFDataRef CFPropertyListCreateData(CFAllocatorRef allocator, CFPropertyListRef propertyList,
                                   CFPropertyListFormat format, CFOptionFlags options, CFErrorRef *error);
CFDataRef CFPropertyListCreateXMLData(CFAllocatorRef allocator,CFPropertyListRef propertyList);
Boolean CFPropertyListIsValid(CFPropertyListRef propertyList,CFPropertyListFormat format);
#ifdef __cplusplus
}
#endif
