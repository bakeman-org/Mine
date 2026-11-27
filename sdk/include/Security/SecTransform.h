/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreFoundation/CFError.h>
#ifdef __cplusplus
extern "C" {
#endif

typedef CFTypeRef SecTransformRef;
extern CFStringRef const kSecTransformInputAttributeName;
extern CFStringRef const kSecTransformOutputAttributeName;
extern CFStringRef const kSecTransformErrorDomain;

enum {
    kSecTransformErrorAttributeNotFound = 1,
    kSecTransformErrorNotInitializedCorrectly = 3,
    kSecTransformErrorMoreThanOneOutput = 4,
    kSecTransformErrorInvalidType = 8,
    kSecTransformErrorInvalidInput = 10,
    kSecTransformErrorUnsupportedAttribute = 12,
    kSecTransformInvalidArgument = 21
};
Boolean SecTransformSetAttribute(SecTransformRef transform, CFStringRef key, CFTypeRef value, CFErrorRef *error);
CFTypeRef SecTransformGetAttribute(SecTransformRef transform, CFStringRef key);
CFTypeRef SecTransformExecute(SecTransformRef transform, CFErrorRef *error) __attribute__((cf_returns_retained));

#ifdef __cplusplus
}
#endif
