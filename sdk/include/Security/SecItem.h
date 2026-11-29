/* SPDX-License-Identifier: MIT -- public item key/query ABI. */
#pragma once
#include <Security/SecBase.h>
#include <CoreFoundation/CFDictionary.h>
#include <CoreFoundation/CFError.h>
#include <CoreFoundation/CFString.h>
#ifdef __cplusplus
extern "C" {
#endif
extern CFStringRef const kSecAttrSubject,kSecClass,kSecClassCertificate,kSecMatchLimit,kSecMatchLimitAll,kSecMatchSearchList,kSecReturnRef;
/* Public item-query keys/values; no storage or entitlement success is implied. */
extern CFStringRef const kSecAttrAccessGroup;
extern CFStringRef const kSecAttrAccessible;
extern CFStringRef const kSecAttrAccessibleWhenUnlocked;
extern CFStringRef const kSecAttrAccount;
extern CFStringRef const kSecAttrGeneric;
extern CFStringRef const kSecAttrService;
extern CFStringRef const kSecAttrServer,kSecAttrSecurityDomain,kSecAttrProtocol,kSecAttrAuthenticationType,kSecAttrPort,kSecAttrPath;
extern CFStringRef const kSecAttrProtocolHTTP,kSecAttrProtocolHTTPS,kSecAttrProtocolFTP,kSecAttrProtocolSSH,kSecAttrProtocolSMB;
extern CFStringRef const kSecAttrProtocolFTPAccount,kSecAttrProtocolFTPPublic,kSecAttrProtocolFTPProxy,
    kSecAttrProtocolHTTPProxy,kSecAttrProtocolHTTPSProxy,kSecAttrProtocolSOCKS,kSecAttrProtocolNNTP,
    kSecAttrProtocolNNTPS,kSecAttrProtocolSMTP,kSecAttrProtocolSMTPS,kSecAttrProtocolPOP,
    kSecAttrProtocolPOPS,kSecAttrProtocolIMAP,kSecAttrProtocolIMAPS,kSecAttrProtocolLDAP,
    kSecAttrProtocolLDAPS,kSecAttrProtocolTelnet,kSecAttrProtocolTelnetS,kSecAttrProtocolAFP,
    kSecAttrProtocolDAAP,kSecAttrProtocoleDarwin,kSecAttrProtocolRTSP,kSecAttrProtocolRTSPS;
extern CFStringRef const kSecAttrAuthenticationTypeDefault,kSecAttrAuthenticationTypeHTTPBasic,kSecAttrAuthenticationTypeHTTPDigest;
extern CFStringRef const kSecAttrApplicationTag;
extern CFStringRef const kSecAttrKeyClass,kSecAttrKeyClassPublic,kSecAttrKeyClassPrivate,kSecAttrKeySizeInBits,kSecAttrKeyType,kSecAttrKeyTypeRSA;
extern CFStringRef const kSecAttrSynchronizable;
extern CFStringRef const kSecClassGenericPassword;
extern CFStringRef const kSecClassInternetPassword;
extern CFStringRef const kSecClassKey;
extern CFStringRef const kSecMatchLimitOne;
extern CFStringRef const kSecMatchItemList;
extern CFStringRef const kSecReturnAttributes;
extern CFStringRef const kSecReturnData;
extern CFStringRef const kSecReturnPersistentRef;
extern CFStringRef const kSecValueData;
extern CFStringRef const kSecValuePersistentRef;
extern const CFStringRef kSecPrivateKeyAttrs;
extern const CFStringRef kSecAttrAccessControl;
extern const CFStringRef kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly;
extern const CFStringRef kSecAttrIsPermanent;
extern const CFStringRef kSecAttrLabel;
extern const CFStringRef kSecAttrTokenIDSecureEnclave;
extern const CFStringRef kSecAttrTokenID;
extern const CFStringRef kSecAttrKeyTypeECSECPrimeRandom;
extern const CFStringRef kSecAttrCanSign;
extern const CFStringRef kSecClassIdentity;
extern const CFStringRef kSecUseAuthenticationContext;
extern const CFStringRef kSecUseDataProtectionKeychain;
extern const CFStringRef kSecAttrAccessibleWhenUnlockedThisDeviceOnly;
extern const CFStringRef kSecAttrApplicationLabel;
extern const CFStringRef kSecValueRef;
extern const CFStringRef kSecAttrCreationDate;
extern const CFStringRef kSecAttrModificationDate;
extern const CFStringRef kSecGuestAttributeAudit;
extern const CFStringRef kSecGuestAttributeDynamicCode;
extern const CFStringRef kSecGuestAttributeDynamicCodeInfoPlist;
typedef const struct __SecAccessControl *SecAccessControlRef;
typedef uint64_t SecAccessControlCreateFlags;
enum { kSecAccessControlUserPresence=1, kSecAccessControlBiometryAny=2,
       kSecAccessControlDevicePasscode=4, kSecAccessControlBiometryCurrentSet=8,
       kSecAccessControlPrivateKeyUsage=16, kSecAccessControlWebAuthentication=32,
       kSecAccessControlAndPrivateKeyUsage=64, kSecAccessControlSymmetricKeyUsage=128 };
SecAccessControlRef SecAccessControlCreateWithFlags(CFAllocatorRef, CFErrorRef *,
                                                    SecAccessControlCreateFlags, CFDictionaryRef);
OSStatus SecItemCopyMatching(CFDictionaryRef,CFTypeRef *);
OSStatus SecItemAdd(CFDictionaryRef,CFTypeRef *);
OSStatus SecItemUpdate(CFDictionaryRef,CFDictionaryRef);
OSStatus SecItemDelete(CFDictionaryRef);
#ifdef __cplusplus
}
#endif
