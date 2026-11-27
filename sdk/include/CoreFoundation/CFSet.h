/* SPDX-License-Identifier: MIT -- public CFSet callback ABI. */
#pragma once
#include <CoreFoundation/CFString.h>
typedef const struct __CFSet *CFSetRef;
typedef struct __CFSet *CFMutableSetRef;
typedef const void *(*CFSetRetainCallBack)(CFAllocatorRef,const void *);
typedef void (*CFSetReleaseCallBack)(CFAllocatorRef,const void *);
typedef CFStringRef (*CFSetCopyDescriptionCallBack)(const void *);
typedef Boolean (*CFSetEqualCallBack)(const void *,const void *);
typedef CFHashCode (*CFSetHashCallBack)(const void *);
typedef struct {
 CFIndex version;
 CFSetRetainCallBack retain;
 CFSetReleaseCallBack release;
 CFSetCopyDescriptionCallBack copyDescription;
 CFSetEqualCallBack equal;
 CFSetHashCallBack hash;
} CFSetCallBacks;
#ifdef __cplusplus
extern "C" {
#endif
CFTypeID CFSetGetTypeID(void);
extern const CFSetCallBacks kCFTypeSetCallBacks;
typedef void (*CFSetApplierFunction)(const void *,void *);
CFSetRef CFSetCreate(CFAllocatorRef,const void **values,CFIndex count,const CFSetCallBacks *);
CFMutableSetRef CFSetCreateMutable(CFAllocatorRef,CFIndex capacity,const CFSetCallBacks *);
CFSetRef CFSetCreateCopy(CFAllocatorRef,CFSetRef);
CFMutableSetRef CFSetCreateMutableCopy(CFAllocatorRef,CFIndex capacity,CFSetRef);
CFIndex CFSetGetCount(CFSetRef);
CFIndex CFSetGetCountOfValue(CFSetRef,const void *);
Boolean CFSetContainsValue(CFSetRef,const void *);
Boolean CFSetGetValueIfPresent(CFSetRef,const void *,const void **);
const void *CFSetGetValue(CFSetRef,const void *);
void CFSetGetValues(CFSetRef,const void **);
void CFSetApplyFunction(CFSetRef,CFSetApplierFunction,void *);
void CFSetAddValue(CFMutableSetRef,const void *);
void CFSetSetValue(CFMutableSetRef,const void *);
void CFSetReplaceValue(CFMutableSetRef,const void *);
void CFSetRemoveValue(CFMutableSetRef,const void *);
void CFSetRemoveAllValues(CFMutableSetRef);
#ifdef __cplusplus
}
#endif
