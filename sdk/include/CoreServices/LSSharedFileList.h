/* SPDX-License-Identifier: MIT -- public opaque ABI subset, real XDG view and owned registration mutations. */
#pragma once
#include <CoreFoundation/CoreFoundation.h>
#include <stdint.h>
typedef struct OpaqueLSSharedFileListRef *LSSharedFileListRef;
typedef struct OpaqueLSSharedFileListItemRef *LSSharedFileListItemRef;
typedef uint32_t LSSharedFileListResolutionFlags;
#ifdef __cplusplus
extern "C" {
#endif
extern const LSSharedFileListItemRef kLSSharedFileListItemLast, kLSSharedFileListItemBeforeFirst;
extern const CFStringRef kLSSharedFileListRecentApplicationItems;
extern const CFStringRef kLSSharedFileListSessionLoginItems;
extern const CFStringRef kLSSharedFileListLoginItemHidden;
LSSharedFileListRef LSSharedFileListCreate(CFAllocatorRef,CFStringRef,CFTypeRef);
CFArrayRef LSSharedFileListCopySnapshot(LSSharedFileListRef,uint32_t *);
CFTypeRef LSSharedFileListItemCopyProperty(LSSharedFileListItemRef,CFStringRef);
CFURLRef LSSharedFileListItemCopyResolvedURL(LSSharedFileListItemRef,LSSharedFileListResolutionFlags,CFErrorRef *);
LSSharedFileListItemRef LSSharedFileListInsertItemURL(LSSharedFileListRef,LSSharedFileListItemRef,CFStringRef,void *,CFURLRef,CFDictionaryRef,CFArrayRef);
int32_t LSSharedFileListItemRemove(LSSharedFileListRef,LSSharedFileListItemRef);
#ifdef __cplusplus
}
#endif
