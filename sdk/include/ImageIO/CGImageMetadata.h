/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreFoundation/CoreFoundation.h>

typedef const struct CGImageMetadata *CGImageMetadataRef;
typedef struct CGImageMetadata *CGMutableImageMetadataRef;
typedef const struct CGImageMetadataTag *CGImageMetadataTagRef;
typedef enum CGImageMetadataType : int32_t {
    kCGImageMetadataTypeInvalid = -1,
    kCGImageMetadataTypeDefault = 0,
    kCGImageMetadataTypeString = 1,
    kCGImageMetadataTypeArrayUnordered = 2,
    kCGImageMetadataTypeArrayOrdered = 3,
    kCGImageMetadataTypeAlternateArray = 4,
    kCGImageMetadataTypeAlternateText = 5,
    kCGImageMetadataTypeStructure = 6
} CGImageMetadataType;
typedef enum CGImageMetadataErrors : int32_t {
    kCGImageMetadataErrorUnknown = 0,
    kCGImageMetadataErrorUnsupportedFormat = 1,
    kCGImageMetadataErrorBadArgument = 2,
    kCGImageMetadataErrorConflictingArguments = 3,
    kCGImageMetadataErrorPrefixConflict = 4
} CGImageMetadataErrors;

#ifdef __cplusplus
extern "C" {
#endif
extern const CFStringRef kCGImageMetadataNamespaceExif, kCGImageMetadataPrefixExif;
extern const CFStringRef kCGImageMetadataNamespaceTIFF, kCGImageMetadataPrefixTIFF;
extern const CFStringRef kCGImageMetadataNamespaceXMPBasic, kCGImageMetadataPrefixXMPBasic;
extern const CFStringRef kCGImageMetadataNamespaceDublinCore, kCGImageMetadataPrefixDublinCore;
extern const CFStringRef kCFErrorDomainCGImageMetadata;
CFTypeID CGImageMetadataGetTypeID(void);
CFTypeID CGImageMetadataTagGetTypeID(void);
CGMutableImageMetadataRef CGImageMetadataCreateMutable(void);
CGMutableImageMetadataRef CGImageMetadataCreateMutableCopy(CGImageMetadataRef);
Boolean CGImageMetadataRegisterNamespaceForPrefix(CGMutableImageMetadataRef, CFStringRef, CFStringRef, CFErrorRef *);
CGImageMetadataRef CGImageMetadataCreateFromXMPData(CFDataRef);
CFDataRef CGImageMetadataCreateXMPData(CGImageMetadataRef, CFDictionaryRef);
CFArrayRef CGImageMetadataCopyTags(CGImageMetadataRef);
CGImageMetadataTagRef CGImageMetadataCopyTagWithPath(CGImageMetadataRef, CGImageMetadataTagRef, CFStringRef);
CFStringRef CGImageMetadataCopyStringValueWithPath(CGImageMetadataRef, CGImageMetadataTagRef, CFStringRef);
Boolean CGImageMetadataSetTagWithPath(CGMutableImageMetadataRef, CGImageMetadataTagRef, CFStringRef, CGImageMetadataTagRef);
Boolean CGImageMetadataSetValueWithPath(CGMutableImageMetadataRef, CGImageMetadataTagRef, CFStringRef, CFTypeRef);
Boolean CGImageMetadataRemoveTagWithPath(CGMutableImageMetadataRef, CGImageMetadataTagRef, CFStringRef);
CGImageMetadataTagRef CGImageMetadataTagCreate(CFStringRef, CFStringRef, CFStringRef, CGImageMetadataType, CFTypeRef);
CGImageMetadataType CGImageMetadataTagGetType(CGImageMetadataTagRef);
CFStringRef CGImageMetadataTagCopyNamespace(CGImageMetadataTagRef);
CFStringRef CGImageMetadataTagCopyPrefix(CGImageMetadataTagRef);
CFStringRef CGImageMetadataTagCopyName(CGImageMetadataTagRef);
CFTypeRef CGImageMetadataTagCopyValue(CGImageMetadataTagRef);
#ifdef __cplusplus
}
#endif
