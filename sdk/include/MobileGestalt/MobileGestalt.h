/* SPDX-License-Identifier: MIT -- independently authored bounded public ABI. */
#pragma once
#include <CoreFoundation/CFBase.h>
#include <CoreFoundation/CFString.h>
#ifdef __cplusplus
extern "C" {
#endif
/* +1 owned result, or NULL for an unavailable/unsupported/non-string question.
 * Supported: ProductVersion, BuildVersion, CPUArchitecture,
 * UserAssignedDeviceName. Versions describe Mine's selected guest profile;
 * the name comes from the actual host. No Apple hardware/permission IDs. */
CFTypeRef _Nullable MGCopyAnswer(CFStringRef _Nullable question)
    __attribute__((cf_returns_retained));
#ifdef __cplusplus
}
#endif
