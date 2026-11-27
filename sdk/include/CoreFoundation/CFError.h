/* SPDX-License-Identifier: MIT -- the actual toll-free NSError object family. */
#pragma once
#include <CoreFoundation/CFBase.h>
#include <CoreFoundation/CFString.h>
#include <CoreFoundation/CFDictionary.h>
#ifdef __OBJC__
@class NSError;
#endif
typedef const struct __attribute__((objc_bridge(NSError))) __CFError *CFErrorRef;
#ifdef __cplusplus
extern "C" {
#endif
extern CFStringRef const kCFErrorDescriptionKey, kCFErrorLocalizedFailureReasonKey;
CFTypeID CFErrorGetTypeID(void);
#pragma clang arc_cf_code_audited begin
CFErrorRef _Nullable CFErrorCreate(CFAllocatorRef _Nullable,CFStringRef _Nonnull,CFIndex,CFDictionaryRef _Nullable);
CFStringRef _Nonnull CFErrorGetDomain(CFErrorRef _Nonnull);
CFIndex CFErrorGetCode(CFErrorRef _Nonnull);
CFDictionaryRef _Nonnull CFErrorCopyUserInfo(CFErrorRef _Nonnull);
CFStringRef _Nonnull CFErrorCopyDescription(CFErrorRef _Nonnull);
CFStringRef _Nullable CFErrorCopyFailureReason(CFErrorRef _Nonnull);
CFStringRef _Nullable CFErrorCopyRecoverySuggestion(CFErrorRef _Nonnull);
#pragma clang arc_cf_code_audited end
#ifdef __cplusplus
}
#endif
