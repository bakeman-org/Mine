/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreFoundation/CFString.h>
#ifdef __cplusplus
extern "C" {
#endif
CFTypeID CFUUIDGetTypeID(void);
typedef const struct __CFUUID *CFUUIDRef;
typedef struct {
    UInt8 byte0, byte1, byte2, byte3, byte4, byte5, byte6, byte7;
    UInt8 byte8, byte9, byte10, byte11, byte12, byte13, byte14, byte15;
} CFUUIDBytes;
CFUUIDRef CFUUIDCreateFromUUIDBytes(CFAllocatorRef allocator, CFUUIDBytes bytes);
CFUUIDRef CFUUIDGetConstantUUIDWithBytes(CFAllocatorRef,UInt8,UInt8,UInt8,UInt8,UInt8,UInt8,UInt8,UInt8,
                                       UInt8,UInt8,UInt8,UInt8,UInt8,UInt8,UInt8,UInt8);
CFUUIDBytes CFUUIDGetUUIDBytes(CFUUIDRef uuid);
CFUUIDRef CFUUIDCreate(CFAllocatorRef allocator);
CFUUIDRef CFUUIDCreateFromString(CFAllocatorRef allocator, CFStringRef string);
CFStringRef CFUUIDCreateString(CFAllocatorRef allocator, CFUUIDRef uuid);
#ifdef __cplusplus
}
#endif
