/* SPDX-License-Identifier: MIT -- public Accessibility ABI subset. */
#pragma once
#include <CoreFoundation/CoreFoundation.h>
#include <sys/types.h>
#ifdef __cplusplus
extern "C" {
#endif

typedef CFTypeRef AXUIElementRef;
typedef CFTypeRef AXValueRef;
typedef int32_t AXError;
enum { kAXErrorSuccess = 0, kAXErrorFailure = -25200 };
typedef int32_t AXValueType;
enum { kAXValueCGPointType = 1, kAXValueCGSizeType = 2, kAXValueCGRectType = 3 };

extern CFStringRef const kAXTrustedCheckOptionPrompt;

Boolean AXIsProcessTrustedWithOptions(CFDictionaryRef options);
AXUIElementRef AXUIElementCreateApplication(pid_t pid);
AXError AXUIElementCopyAttributeValue(AXUIElementRef element, CFStringRef attribute, CFTypeRef *value);
AXError AXUIElementCopyAttributeValues(AXUIElementRef element, CFStringRef attribute,
    CFIndex index, CFIndex maxValues, CFArrayRef *values);
AXError AXUIElementGetAttributeValueCount(AXUIElementRef element, CFStringRef attribute, CFIndex *count);
AXError AXUIElementPerformAction(AXUIElementRef element, CFStringRef action);
Boolean AXValueGetValue(AXValueRef value, AXValueType type, void *out);

#ifdef __cplusplus
}
#endif
