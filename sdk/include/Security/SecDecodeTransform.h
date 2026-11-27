/* SPDX-License-Identifier: MIT */
#pragma once
#include <Security/SecEncodeTransform.h>
#ifdef __cplusplus
extern "C" {
#endif

extern CFStringRef const kSecDecodeTypeAttribute;
SecTransformRef SecDecodeTransformCreate(CFTypeRef encoding, CFErrorRef *error);

#ifdef __cplusplus
}
#endif
