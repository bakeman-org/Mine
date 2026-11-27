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
#ifdef __cplusplus
}
#endif
