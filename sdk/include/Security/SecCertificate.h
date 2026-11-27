/* SPDX-License-Identifier: MIT -- independent declarations for supported public certificate APIs. */
#pragma once
#include <Security/SecBase.h>
#include <Security/cssmtype.h>
#include <Security/x509defs.h>
#include <CoreFoundation/CFData.h>
#include <CoreFoundation/CFError.h>
typedef const struct __SecCertificate *SecCertificateRef;
#ifdef __cplusplus
extern "C" {
#endif
CFTypeID SecCertificateGetTypeID(void);
SecCertificateRef SecCertificateCreateWithData(CFAllocatorRef,CFDataRef);
OSStatus SecCertificateCreateFromData(const CSSM_DATA *,CSSM_CERT_TYPE,CSSM_CERT_ENCODING,SecCertificateRef *);
CFDataRef SecCertificateCopyData(SecCertificateRef);
CFStringRef SecCertificateCopySubjectSummary(SecCertificateRef);
OSStatus SecCertificateCopyCommonName(SecCertificateRef,CFStringRef *);
OSStatus SecCertificateGetData(SecCertificateRef,CSSM_DATA *);
OSStatus SecCertificateGetSubject(SecCertificateRef,const CSSM_X509_NAME **);
OSStatus SecCertificateGetCLHandle(SecCertificateRef,CSSM_CL_HANDLE *);
CFDataRef SecCertificateCopyNormalizedIssuerContent(SecCertificateRef,CFErrorRef *);
CFDataRef SecCertificateCopyNormalizedIssuerSequence(SecCertificateRef);
#ifdef __cplusplus
}
#endif
