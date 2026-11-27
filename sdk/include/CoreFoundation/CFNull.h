/* SPDX-License-Identifier: MIT -- public shared null object ABI. */
#pragma once
#include <CoreFoundation/CFBase.h>
typedef const struct __CFNull *CFNullRef;
#ifdef __cplusplus
extern "C" {
#endif
extern const CFNullRef kCFNull;
CFTypeID CFNullGetTypeID(void);
#ifdef __cplusplus
}
#endif
