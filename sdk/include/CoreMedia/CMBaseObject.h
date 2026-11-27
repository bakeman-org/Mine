/* SPDX-License-Identifier: MIT -- LP64 CoreMedia component object ABI. */
#pragma once
#include <CoreFoundation/CoreFoundation.h>
#include <MacTypes.h>
#include <stddef.h>
typedef struct OpaqueCMBaseObject *CMBaseObjectRef;
typedef const void *CMBaseClassID;
#if defined(__x86_64__) || defined(__i386__)
#pragma pack(push, 4)
#endif
typedef struct CMBaseClass {
    uint32_t version;
    size_t derivedStorageSize;
    void *reserved;
    OSStatus (*invalidate)(CMBaseObjectRef);
    void (*finalize)(CMBaseObjectRef);
    CFStringRef (*copyDebugDescription)(CMBaseObjectRef);
    OSStatus (*copyProperty)(CMBaseObjectRef, CFStringRef, CFAllocatorRef, void *);
    OSStatus (*setProperty)(CMBaseObjectRef, CFStringRef, CFTypeRef);
} CMBaseClass;
typedef struct CMBaseVTable {
    uintptr_t reserved;
    const CMBaseClass *baseClass;
    const void *derivedClass;
} CMBaseVTable;
#if defined(__x86_64__) || defined(__i386__)
#pragma pack(pop)
#endif
#ifdef __cplusplus
extern "C" {
#endif
OSStatus CMDerivedObjectCreate(CFAllocatorRef allocator, const CMBaseVTable *table,
                               CMBaseClassID classID, CMBaseObjectRef *out);
const CMBaseVTable *CMBaseObjectGetVTable(CMBaseObjectRef object);
void *CMBaseObjectGetDerivedStorage(CMBaseObjectRef object);
#ifdef __cplusplus
}
#endif
