/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreFoundation/CoreFoundation.h>
CF_EXTERN_C_BEGIN
typedef const struct __CFHost *CFHostRef;
typedef int32_t CFHostInfoType;
enum { kCFHostAddresses=0, kCFHostNames=1, kCFHostReachability=2 };
extern const SInt32 kCFStreamErrorDomainNetDB;
CFTypeID CFHostGetTypeID(void);
CFHostRef CFHostCreateWithName(CFAllocatorRef,CFStringRef);
CFHostRef CFHostCreateWithAddress(CFAllocatorRef,CFDataRef);
CFHostRef CFHostCreateCopy(CFAllocatorRef,CFHostRef);
Boolean CFHostStartInfoResolution(CFHostRef,CFHostInfoType,CFStreamError *);
void CFHostCancelInfoResolution(CFHostRef,CFHostInfoType);
CFArrayRef CFHostGetAddressing(CFHostRef,Boolean *);
CFArrayRef CFHostGetNames(CFHostRef,Boolean *);
CF_EXTERN_C_END
