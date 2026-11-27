/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreFoundation/CFString.h>
typedef const struct __CFDictionary *CFDictionaryRef;
typedef struct __CFDictionary *CFMutableDictionaryRef;
typedef void (*CFDictionaryApplierFunction)(const void *key,const void *value,void *context);
typedef struct CFDictionaryKeyCallBacks {
    CFIndex version;
    const void *(*retain)(CFAllocatorRef,const void *);
    void (*release)(CFAllocatorRef,const void *);
    CFStringRef (*copyDescription)(const void *);
    Boolean (*equal)(const void *,const void *);
    CFHashCode (*hash)(const void *);
} CFDictionaryKeyCallBacks;
typedef struct CFDictionaryValueCallBacks {
    CFIndex version;
    const void *(*retain)(CFAllocatorRef,const void *);
    void (*release)(CFAllocatorRef,const void *);
    CFStringRef (*copyDescription)(const void *);
    Boolean (*equal)(const void *,const void *);
} CFDictionaryValueCallBacks;
#ifdef __cplusplus
extern "C" {
#endif
CFTypeID CFDictionaryGetTypeID(void);
extern const CFDictionaryKeyCallBacks kCFTypeDictionaryKeyCallBacks;
extern const CFDictionaryKeyCallBacks kCFCopyStringDictionaryKeyCallBacks;
extern const CFDictionaryValueCallBacks kCFTypeDictionaryValueCallBacks;
CFDictionaryRef CFDictionaryCreate(CFAllocatorRef,const void **,const void **,CFIndex,const CFDictionaryKeyCallBacks *,const CFDictionaryValueCallBacks *);
CFDictionaryRef CFDictionaryCreateCopy(CFAllocatorRef,CFDictionaryRef);
CFMutableDictionaryRef CFDictionaryCreateMutableCopy(CFAllocatorRef,CFIndex,CFDictionaryRef);
void CFDictionaryAddValue(CFMutableDictionaryRef,const void *,const void *);
Boolean CFDictionaryGetValueIfPresent(CFDictionaryRef,const void *,const void **);
void CFDictionaryGetKeysAndValues(CFDictionaryRef,const void **,const void **);
void CFDictionaryApplyFunction(CFDictionaryRef,CFDictionaryApplierFunction,void *);
void CFDictionaryRemoveValue(CFMutableDictionaryRef,const void *);
void CFDictionaryRemoveAllValues(CFMutableDictionaryRef);
CFMutableDictionaryRef CFDictionaryCreateMutable(CFAllocatorRef,CFIndex,const CFDictionaryKeyCallBacks *,const CFDictionaryValueCallBacks *);
void CFDictionarySetValue(CFMutableDictionaryRef,const void *,const void *);
void CFDictionaryReplaceValue(CFMutableDictionaryRef,const void *,const void *);
const void *CFDictionaryGetValue(CFDictionaryRef,const void *);
Boolean CFDictionaryContainsKey(CFDictionaryRef, const void *);
CFIndex CFDictionaryGetCountOfKey(CFDictionaryRef, const void *);
CFIndex CFDictionaryGetCount(CFDictionaryRef);
#ifdef __cplusplus
}
#endif
