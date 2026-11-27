/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreFoundation/CFURL.h>
#include <CoreFoundation/CFArray.h>
#include <CoreFoundation/CFDictionary.h>
#include <CoreFoundation/CFData.h>
#ifdef __cplusplus
extern "C" {
#endif
typedef CFIndex CFURLError;
enum {
    kCFURLUnknownError=-10, kCFURLUnknownSchemeError=-11,
    kCFURLResourceNotFoundError=-12, kCFURLResourceAccessViolationError=-13,
    kCFURLRemoteHostUnavailableError=-14, kCFURLImproperArgumentsError=-15,
    kCFURLUnknownPropertyKeyError=-16, kCFURLPropertyKeyUnavailableError=-17,
    kCFURLTimeoutError=-18
};
extern CFStringRef const kCFURLFileExists, kCFURLFilePOSIXMode,
    kCFURLFileDirectoryContents, kCFURLFileLength,
    kCFURLFileLastModificationTime, kCFURLFileOwnerID;
Boolean CFURLCreateDataAndPropertiesFromResource(CFAllocatorRef, CFURLRef, CFDataRef *,
                                                CFDictionaryRef *, CFArrayRef, SInt32 *);
Boolean CFURLWriteDataAndPropertiesToResource(CFURLRef, CFDataRef, CFDictionaryRef, SInt32 *);
#ifdef __cplusplus
}
#endif
