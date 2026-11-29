/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreFoundation/CFString.h>
typedef const struct __CFArray *CFArrayRef;
typedef struct __CFArray *CFMutableArrayRef;
typedef struct CFArrayCallBacks {
    CFIndex version;
    const void *(*retain)(CFAllocatorRef, const void *);
    void (*release)(CFAllocatorRef, const void *);
    CFStringRef (*copyDescription)(const void *);
    Boolean (*equal)(const void *, const void *);
} CFArrayCallBacks;
#ifdef __cplusplus
extern "C" {
#endif
CFTypeID CFArrayGetTypeID(void);
extern const CFArrayCallBacks kCFTypeArrayCallBacks;
CFArrayRef CFArrayCreate(CFAllocatorRef, const void **, CFIndex, const CFArrayCallBacks *);
CFArrayRef CFArrayCreateCopy(CFAllocatorRef, CFArrayRef);
CFMutableArrayRef CFArrayCreateMutable(CFAllocatorRef, CFIndex, const CFArrayCallBacks *);
CFMutableArrayRef CFArrayCreateMutableCopy(CFAllocatorRef, CFIndex, CFArrayRef);
CFIndex CFArrayGetCount(CFArrayRef);
const void *CFArrayGetValueAtIndex(CFArrayRef, CFIndex);
Boolean CFArrayContainsValue(CFArrayRef, CFRange, const void *);
CFIndex CFArrayGetFirstIndexOfValue(CFArrayRef, CFRange, const void *);
typedef void (*CFArrayApplierFunction)(const void *value, void *context);
void CFArrayApplyFunction(CFArrayRef array, CFRange range, CFArrayApplierFunction applier, void *context);
CFIndex CFArrayGetLastIndexOfValue(CFArrayRef, CFRange, const void *);
void CFArraySetValueAtIndex(CFMutableArrayRef, CFIndex, const void *);
void CFArrayReplaceValues(CFMutableArrayRef, CFRange, const void **, CFIndex);
void CFArrayInsertValueAtIndex(CFMutableArrayRef, CFIndex, const void *);
void CFArrayRemoveValueAtIndex(CFMutableArrayRef, CFIndex);
void CFArrayRemoveAllValues(CFMutableArrayRef);
void CFArrayAppendValue(CFMutableArrayRef, const void *);
void CFArrayAppendArray(CFMutableArrayRef, CFArrayRef, CFRange);
void CFArraySortValues(CFMutableArrayRef, CFRange, CFComparatorFunction, void *);
CFIndex CFArrayGetCountOfValue(CFArrayRef, CFRange, const void *);
#ifdef __cplusplus
}
#endif
