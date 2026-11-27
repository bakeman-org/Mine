/* SPDX-License-Identifier: MIT -- public trust-settings value ABI. */
#pragma once
#include <Security/SecBase.h>
#include <Security/SecCertificate.h>
#include <CoreFoundation/CFArray.h>
typedef uint32_t SecTrustSettingsDomain;
enum {
    kSecTrustSettingsDomainUser = 0,
    kSecTrustSettingsDomainAdmin = 1,
    kSecTrustSettingsDomainSystem = 2
};
typedef uint32_t SecTrustSettingsResult;
enum {
    kSecTrustSettingsResultInvalid = 0,
    kSecTrustSettingsResultTrustRoot = 1,
    kSecTrustSettingsResultTrustAsRoot = 2,
    kSecTrustSettingsResultDeny = 3,
    kSecTrustSettingsResultUnspecified = 4
};
#define kSecTrustSettingsPolicy CFSTR("kSecTrustSettingsPolicy")
#define kSecTrustSettingsResult CFSTR("kSecTrustSettingsResult")
#ifdef __cplusplus
extern "C" {
#endif
OSStatus SecTrustSettingsCopyCertificates(SecTrustSettingsDomain, CFArrayRef *);
OSStatus SecTrustSettingsCopyTrustSettings(SecCertificateRef, SecTrustSettingsDomain, CFArrayRef *);
#ifdef __cplusplus
}
#endif
