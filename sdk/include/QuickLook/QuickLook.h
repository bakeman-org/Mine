/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreFoundation/CFDictionary.h>
#include <CoreFoundation/CFURL.h>
#include <CoreGraphics/CGImage.h>

#ifdef __cplusplus
extern "C" {
#endif
extern CFStringRef const kQLThumbnailOptionIconModeKey;
extern CFStringRef const kQLThumbnailOptionScaleFactorKey;
CGImageRef QLThumbnailImageCreate(CFAllocatorRef, CFURLRef, CGSize, CFDictionaryRef);
#ifdef __cplusplus
}
#endif
