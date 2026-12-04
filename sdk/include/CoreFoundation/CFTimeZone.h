/* SPDX-License-Identifier: MIT -- independently declared public CoreFoundation ABI. */
#pragma once
#include <CoreFoundation/CFString.h>
typedef const struct __CFTimeZone *CFTimeZoneRef;
#ifdef __cplusplus
extern "C" {
#endif
CFTypeID CFTimeZoneGetTypeID(void);
CFTimeZoneRef CFTimeZoneCreateWithName(CFAllocatorRef, CFStringRef, Boolean);
CFTimeZoneRef CFTimeZoneCopySystem(void);
CFStringRef CFTimeZoneGetName(CFTimeZoneRef);
void CFTimeZoneResetSystem(void);
#ifdef __cplusplus
}
#endif
