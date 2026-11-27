/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreFoundation/CFDictionary.h>
typedef const struct __CFAttributedString *CFAttributedStringRef;
typedef struct __CFAttributedString *CFMutableAttributedStringRef;
#ifdef __cplusplus
extern "C" {
#endif
CFTypeID CFAttributedStringGetTypeID(void);
CFAttributedStringRef CFAttributedStringCreate(CFAllocatorRef,CFStringRef,CFDictionaryRef);
CFAttributedStringRef CFAttributedStringCreateCopy(CFAllocatorRef,CFAttributedStringRef);
CFStringRef CFAttributedStringGetString(CFAttributedStringRef);
CFIndex CFAttributedStringGetLength(CFAttributedStringRef);
CFDictionaryRef CFAttributedStringGetAttributes(CFAttributedStringRef,CFIndex,CFRange *);
CFTypeRef CFAttributedStringGetAttribute(CFAttributedStringRef,CFIndex,CFStringRef,CFRange *);
CFMutableAttributedStringRef CFAttributedStringCreateMutable(CFAllocatorRef,CFIndex);
void CFAttributedStringReplaceString(CFMutableAttributedStringRef,CFRange,CFStringRef);
void CFAttributedStringSetAttribute(CFMutableAttributedStringRef,CFRange,CFStringRef,CFTypeRef);
void CFAttributedStringRemoveAttribute(CFMutableAttributedStringRef,CFRange,CFStringRef);
#ifdef __cplusplus
}
#endif
