/* SPDX-License-Identifier: MIT */
#import <Foundation/Foundation.h>
#include <Security/Security.h>

CFStringRef const kSecDigestSHA2 = CFSTR("SHA2 Digest");
CFStringRef const kSecDigestTypeAttribute = CFSTR("DigestType");
CFStringRef const kSecDigestLengthAttribute = CFSTR("DigestLength");
CFStringRef const kSecInputIsAttributeName = CFSTR("InputIs");
CFStringRef const kSecInputIsDigest = CFSTR("Digest");

SecAccessControlRef SecAccessControlCreateWithFlags(CFAllocatorRef allocator, CFErrorRef *error,
                                                    SecAccessControlCreateFlags flags, CFDictionaryRef options)
{
    (void)allocator; (void)flags; (void)options;
    if (error) *error = NULL;
    return (SecAccessControlRef)[NSObject new];
}

static SecTransformRef opaqueTransform(void)
{
    return (SecTransformRef)[NSObject new];
}

SecGroupTransformRef SecTransformCreateGroupTransform(void)
{
    return (SecGroupTransformRef)opaqueTransform();
}

SecTransformRef SecTransformCreateReadTransformWithReadStream(CFReadStreamRef stream)
{
    (void)stream;
    return opaqueTransform();
}

SecTransformRef SecDigestTransformCreate(CFTypeRef digestType, size_t digestLength, CFErrorRef *error)
{
    (void)digestType;
    (void)digestLength;
    if (error) *error = NULL;
    return opaqueTransform();
}

SecTransformRef SecVerifyTransformCreate(SecKeyRef key, CFDataRef signature, CFErrorRef *error)
{
    if (error) *error = NULL;
    return key && signature ? opaqueTransform() : NULL;
}

Boolean SecTransformConnectTransforms(SecTransformRef source, CFStringRef sourceOutputName,
    SecTransformRef destination, CFStringRef destinationInputName,
    SecGroupTransformRef group, CFErrorRef *error)
{
    (void)sourceOutputName;
    (void)destinationInputName;
    if (error) *error = NULL;
    return source && destination && group;
}

OSStatus SecItemImport(CFDataRef importedData, CFStringRef *fileName,
    SecExternalFormat *format, SecExternalItemType *itemType,
    SecItemImportExportFlags flags, void *keyParams, void *importExporter,
    CFArrayRef *items)
{
    (void)importedData;
    (void)fileName;
    (void)format;
    (void)itemType;
    (void)flags;
    (void)keyParams;
    (void)importExporter;
    if (items) *items = NULL;
    return errSecUnimplemented;
}

OSStatus AuthorizationRightGet(const char *rightName, CFDictionaryRef *rightDefinition)
{
    if (rightDefinition) *rightDefinition = NULL;
    if (!rightName) return errAuthorizationInvalidPointer;
    // No policy database is installed, so no right definition exists.
    return errAuthorizationDenied;
}

OSStatus AuthorizationRightSet(AuthorizationRef authorization, const char *rightName,
    CFTypeRef rightDefinition, CFStringRef descriptionKey, CFBundleRef bundle,
    CFStringRef localeTableName)
{
    (void)authorization;
    (void)descriptionKey;
    (void)bundle;
    (void)localeTableName;
    if (!rightName || !rightDefinition) return errAuthorizationInvalidPointer;
    // No policy database is installed, so no right definition can be modified.
    return errAuthorizationDenied;
}

OSStatus AuthorizationCreate(AuthorizationRightsRef rights,
    AuthorizationEnvironmentRef environment, AuthorizationFlags flags,
    AuthorizationRef *authorization)
{
    (void)rights;
    (void)environment;
    (void)flags;
    if (authorization) *authorization = NULL;
    return errSecUnimplemented;
}

OSStatus AuthorizationCopyRights(AuthorizationRef authorization,
    AuthorizationRightsRef rights, AuthorizationEnvironmentRef environment,
    AuthorizationFlags flags, AuthorizationRightsRef *authorizedRights)
{
    (void)authorization;
    (void)rights;
    (void)environment;
    (void)flags;
    if (authorizedRights) *authorizedRights = NULL;
    return errSecUnimplemented;
}

OSStatus AuthorizationFree(AuthorizationRef authorization, AuthorizationFlags flags)
{
    (void)authorization;
    (void)flags;
    return errSecUnimplemented;
}

CFStringRef const kSMDomainSystemLaunchd = CFSTR("system.launchd.domain");
CFStringRef const kSMDomainUserLaunchd = CFSTR("user.launchd.domain");

CFArrayRef SMCopyAllJobDictionaries(CFStringRef domain)
{
    (void)domain;
    return (CFArrayRef)[[NSArray array] retain];
}

Boolean SMLoginItemSetEnabled(CFStringRef identifier, Boolean enabled)
{
    (void)identifier; (void)enabled;
    return true;
}
