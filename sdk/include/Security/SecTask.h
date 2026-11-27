/* SPDX-License-Identifier: MIT */
#pragma once
#include <Security/SecBase.h>
#include <CoreFoundation/CFError.h>
typedef const struct __SecTask *SecTaskRef;
#ifdef __cplusplus
extern "C" {
#endif
CFTypeID SecTaskGetTypeID(void);
SecTaskRef SecTaskCreateFromSelf(CFAllocatorRef allocator);
CFTypeRef SecTaskCopyValueForEntitlement(SecTaskRef task, CFStringRef entitlement, CFErrorRef *error);
#ifdef __cplusplus
}
#endif
