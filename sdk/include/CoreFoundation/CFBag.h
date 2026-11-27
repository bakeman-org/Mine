/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreFoundation/CFString.h>

typedef const struct __CFBag *CFBagRef;
typedef struct __CFBag *CFMutableBagRef;
typedef const void *(*CFBagRetainCallBack)(CFAllocatorRef,const void *);
typedef void (*CFBagReleaseCallBack)(CFAllocatorRef,const void *);
typedef CFStringRef (*CFBagCopyDescriptionCallBack)(const void *);
typedef Boolean (*CFBagEqualCallBack)(const void *,const void *);
typedef CFHashCode (*CFBagHashCallBack)(const void *);
typedef void (*CFBagApplierFunction)(const void *,void *);
typedef struct {
    CFIndex version;
    CFBagRetainCallBack retain;
    CFBagReleaseCallBack release;
    CFBagCopyDescriptionCallBack copyDescription;
    CFBagEqualCallBack equal;
    CFBagHashCallBack hash;
} CFBagCallBacks;

CF_EXTERN_C_BEGIN
extern const CFBagCallBacks kCFTypeBagCallBacks, kCFCopyStringBagCallBacks;
CFTypeID CFBagGetTypeID(void);
CFBagRef CFBagCreate(CFAllocatorRef,const void **,CFIndex,const CFBagCallBacks *);
CFBagRef CFBagCreateCopy(CFAllocatorRef,CFBagRef);
CFMutableBagRef CFBagCreateMutable(CFAllocatorRef,CFIndex,const CFBagCallBacks *);
CFMutableBagRef CFBagCreateMutableCopy(CFAllocatorRef,CFIndex,CFBagRef);
CFIndex CFBagGetCount(CFBagRef);
CFIndex CFBagGetCountOfValue(CFBagRef,const void *);
Boolean CFBagContainsValue(CFBagRef,const void *);
const void *CFBagGetValue(CFBagRef,const void *);
Boolean CFBagGetValueIfPresent(CFBagRef,const void *,const void **);
void CFBagGetValues(CFBagRef,const void **);
void CFBagApplyFunction(CFBagRef,CFBagApplierFunction,void *);
void CFBagAddValue(CFMutableBagRef,const void *);
void CFBagReplaceValue(CFMutableBagRef,const void *);
void CFBagSetValue(CFMutableBagRef,const void *);
void CFBagRemoveValue(CFMutableBagRef,const void *);
void CFBagRemoveAllValues(CFMutableBagRef);
CF_EXTERN_C_END
