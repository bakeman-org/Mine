/* SPDX-License-Identifier: MIT -- certificate/private-key identity ABI. */
#pragma once
#include <Security/SecCertificate.h>
#include <Security/SecKey.h>
typedef const struct __SecIdentity *SecIdentityRef;
#ifdef __cplusplus
extern "C" {
#endif
CFTypeID SecIdentityGetTypeID(void);
OSStatus SecIdentityCopyCertificate(SecIdentityRef, SecCertificateRef *);
OSStatus SecIdentityCopyPrivateKey(SecIdentityRef, SecKeyRef *);
OSStatus SecIdentityCopyPreferred(CFStringRef, SecCertificateRef, CFArrayRef);
#ifdef __cplusplus
}
#endif
