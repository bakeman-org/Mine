/* SPDX-License-Identifier: MIT -- version0 CF runtime shared with Mine ObjC identity/lifetime. */
#pragma once
#include <CoreFoundation/CFBase.h>
#include <CoreFoundation/CFString.h>
#include <CoreFoundation/CFDictionary.h>
#include <stdint.h>
typedef struct __CFRuntimeBase {uintptr_t _cfisa;uint64_t _cfinfoa;} CFRuntimeBase;
typedef struct __CFRuntimeClass {
 CFIndex version;
 const char *className;
 void (*init)(CFTypeRef);
 CFTypeRef (*copy)(CFAllocatorRef,CFTypeRef);
 void (*finalize)(CFTypeRef);
 Boolean (*equal)(CFTypeRef,CFTypeRef);
 CFHashCode (*hash)(CFTypeRef);
 CFStringRef (*copyFormattingDesc)(CFTypeRef,CFDictionaryRef);
 CFStringRef (*copyDebugDesc)(CFTypeRef);
 void (*reclaim)(CFTypeRef);
 uint32_t (*refcount)(intptr_t,CFTypeRef);
 uintptr_t requiredAlignment;
} CFRuntimeClass;
#ifdef __cplusplus
extern "C" {
#endif
CFTypeID _CFRuntimeRegisterClass(const CFRuntimeClass *descriptor);
const CFRuntimeClass *_CFRuntimeGetClassWithTypeID(CFTypeID type);
CFTypeRef _CFRuntimeCreateInstance(CFAllocatorRef allocator,CFTypeID type,CFIndex extraBytes,unsigned char *category);
CFHashCode CFHash(CFTypeRef object);
CFStringRef CFCopyDescription(CFTypeRef object);
#ifdef __cplusplus
}
#endif
