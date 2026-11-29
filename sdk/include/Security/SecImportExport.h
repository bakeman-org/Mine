/* SPDX-License-Identifier: MIT -- PKCS#12 import ABI. */
#pragma once
#include <CoreFoundation/CFArray.h>
#include <CoreFoundation/CFDictionary.h>
#include <Security/SecIdentity.h>
#ifdef __cplusplus
extern "C" {
#endif
extern const CFStringRef kSecImportExportPassphrase, kSecImportExportKeychain,
    kSecImportExportAccess;
extern const CFStringRef kSecImportItemIdentity, kSecImportItemCertChain, kSecImportItemTrust,
    kSecImportItemLabel, kSecImportItemKeyID;
OSStatus SecPKCS12Import(CFDataRef, CFDictionaryRef, CFArrayRef *);
typedef uint32_t SecItemImportExportFlags;
typedef uint32_t SecExternalFormat;
typedef uint32_t SecExternalItemType;
enum { kSecFormatOpenSSL = 17, kSecItemTypePublicKey = 6 };
OSStatus SecItemImport(CFDataRef importedData, CFStringRef *fileName,
    SecExternalFormat *format, SecExternalItemType *itemType,
    SecItemImportExportFlags flags, void *keyParams, void *importExporter,
    CFArrayRef *items);
#ifdef __cplusplus
}
#endif
