/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreFoundation/CFBase.h>
typedef const struct __CFData *CFDataRef;
typedef struct __CFData *CFMutableDataRef;
#ifdef __cplusplus
extern "C" {
#endif
CFTypeID CFDataGetTypeID(void);
CFDataRef CFDataCreateCopy(CFAllocatorRef, CFDataRef);
CFMutableDataRef CFDataCreateMutableCopy(CFAllocatorRef, CFIndex capacity, CFDataRef);
void CFDataGetBytes(CFDataRef, CFRange, UInt8 *);
CFDataRef CFDataCreate(CFAllocatorRef, const UInt8 *, CFIndex);
CFDataRef CFDataCreateWithBytesNoCopy(CFAllocatorRef, const UInt8 *, CFIndex, CFAllocatorRef);
const UInt8 *CFDataGetBytePtr(CFDataRef);
CFIndex CFDataGetLength(CFDataRef);
CFMutableDataRef CFDataCreateMutable(CFAllocatorRef allocator,CFIndex capacity);
void CFDataSetLength(CFMutableDataRef data,CFIndex length);
void CFDataAppendBytes(CFMutableDataRef data,const UInt8 *bytes,CFIndex length);
UInt8 *CFDataGetMutableBytePtr(CFMutableDataRef data);
#ifdef __cplusplus
}
#endif
