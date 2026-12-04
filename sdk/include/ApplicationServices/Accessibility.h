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
Boolean AXIsProcessTrusted(void);
AXUIElementRef AXUIElementCreateApplication(pid_t pid);
AXError AXUIElementCopyAttributeValue(AXUIElementRef element, CFStringRef attribute, CFTypeRef *value);
AXError AXUIElementCopyAttributeValues(AXUIElementRef element, CFStringRef attribute,
    CFIndex index, CFIndex maxValues, CFArrayRef *values);
AXError AXUIElementGetAttributeValueCount(AXUIElementRef element, CFStringRef attribute, CFIndex *count);
AXError AXUIElementPerformAction(AXUIElementRef element, CFStringRef action);
Boolean AXValueGetValue(AXValueRef value, AXValueType type, void *out);

typedef CFTypeRef AXObserverRef;
typedef CFTypeRef AXTextMarkerRef, *AXTextMarkerMutableRef;
typedef CFTypeRef AXTextMarkerRangeRef;
typedef void (*AXObserverCallback)(AXObserverRef,AXUIElementRef,CFStringRef,void *);
typedef void (*AXObserverCallbackWithInfo)(AXObserverRef,AXUIElementRef,CFStringRef,CFDictionaryRef,void *);
CFTypeID AXUIElementGetTypeID(void);
CFTypeID AXValueGetTypeID(void);
CFTypeID AXTextMarkerGetTypeID(void);
CFTypeID AXTextMarkerRangeGetTypeID(void);
AXValueRef AXValueCreate(AXValueType type,const void *value);
AXValueType AXValueGetType(AXValueRef value);
AXError AXUIElementCopyActionNames(AXUIElementRef,CFArrayRef *);
AXError AXUIElementCopyAttributeNames(AXUIElementRef,CFArrayRef *);
AXError AXUIElementCopyParameterizedAttributeNames(AXUIElementRef,CFArrayRef *);
AXError AXUIElementCopyParameterizedAttributeValue(AXUIElementRef,CFStringRef,CFTypeRef,CFTypeRef *);
AXError AXUIElementSetAttributeValue(AXUIElementRef,CFStringRef,CFTypeRef);
AXError AXObserverCreateWithInfoCallback(pid_t,AXObserverCallbackWithInfo,AXObserverRef *);
AXError AXObserverAddNotification(AXObserverRef,AXUIElementRef,CFStringRef,void *);
CFRunLoopSourceRef AXObserverGetRunLoopSource(AXObserverRef);
AXTextMarkerRef AXTextMarkerCreate(CFAllocatorRef,const uint8_t *,CFIndex);
const uint8_t *AXTextMarkerGetBytePtr(AXTextMarkerRef);
size_t AXTextMarkerGetLength(AXTextMarkerRef);
AXTextMarkerRangeRef AXTextMarkerRangeCreate(CFAllocatorRef,AXTextMarkerRef,AXTextMarkerRef);
AXTextMarkerRef AXTextMarkerRangeCopyStartMarker(AXTextMarkerRangeRef);
AXTextMarkerRef AXTextMarkerRangeCopyEndMarker(AXTextMarkerRangeRef);
Boolean SetApplicationIsDaemon(Boolean);

#ifdef __cplusplus
}
#endif
