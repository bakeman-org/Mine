/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreFoundation/CFError.h>
#include <CoreFoundation/CFStream.h>
#include <Security/SecKey.h>
#include <stddef.h>
#ifdef __cplusplus
extern "C" {
#endif

typedef CFTypeRef SecTransformRef;
typedef CFTypeRef SecGroupTransformRef;
extern CFStringRef const kSecTransformInputAttributeName;
extern CFStringRef const kSecTransformOutputAttributeName;
extern CFStringRef const kSecTransformErrorDomain;
extern CFStringRef const kSecDigestSHA2;
extern CFStringRef const kSecDigestTypeAttribute;
extern CFStringRef const kSecDigestLengthAttribute;
extern CFStringRef const kSecInputIsAttributeName;
extern CFStringRef const kSecInputIsDigest;

enum {
    kSecTransformErrorAttributeNotFound = 1,
    kSecTransformErrorNotInitializedCorrectly = 3,
    kSecTransformErrorMoreThanOneOutput = 4,
    kSecTransformErrorInvalidType = 8,
    kSecTransformErrorInvalidInput = 10,
    kSecTransformErrorUnsupportedAttribute = 12,
    kSecTransformInvalidArgument = 21
};
Boolean SecTransformSetAttribute(SecTransformRef transform, CFStringRef key, CFTypeRef value, CFErrorRef *error);
CFTypeRef SecTransformGetAttribute(SecTransformRef transform, CFStringRef key);
CFTypeRef SecTransformExecute(SecTransformRef transform, CFErrorRef *error) __attribute__((cf_returns_retained));
SecGroupTransformRef SecTransformCreateGroupTransform(void);
SecTransformRef SecTransformCreateReadTransformWithReadStream(CFReadStreamRef stream);
SecTransformRef SecDigestTransformCreate(CFTypeRef digestType, size_t digestLength, CFErrorRef *error);
SecTransformRef SecVerifyTransformCreate(SecKeyRef key, CFDataRef signature, CFErrorRef *error);
Boolean SecTransformConnectTransforms(SecTransformRef source, CFStringRef sourceOutputName,
    SecTransformRef destination, CFStringRef destinationInputName,
    SecGroupTransformRef group, CFErrorRef *error);

#ifdef __cplusplus
}
#endif
