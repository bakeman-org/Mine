/* SPDX-License-Identifier: MIT -- independent public policy value ABI. */
#pragma once
#include <Security/SecBase.h>
#include <Security/cssmtype.h>
#include <CoreFoundation/CFDictionary.h>
#include <CoreFoundation/CFString.h>
typedef const struct __SecPolicy *SecPolicyRef;
typedef const struct __SecPolicySearch *SecPolicySearchRef;
#ifdef __cplusplus
extern "C" {
#endif
extern CFStringRef const kSecPolicyOid,kSecPolicyAppleSSL;
CFTypeID SecPolicyGetTypeID(void);
SecPolicyRef SecPolicyCreateSSL(Boolean,CFStringRef);
SecPolicyRef SecPolicyCreateBasicX509(void);
SecPolicyRef SecPolicyCreateRevocation(CFOptionFlags);
CFDictionaryRef SecPolicyCopyProperties(SecPolicyRef);
OSStatus SecPolicySetValue(SecPolicyRef,const CSSM_DATA *);
OSStatus SecPolicySearchCreate(CSSM_CERT_TYPE,const CSSM_OID *,const CSSM_DATA *,SecPolicySearchRef *);
OSStatus SecPolicySearchCopyNext(SecPolicySearchRef,SecPolicyRef *);
#ifdef __cplusplus
}
#endif

#ifdef __cplusplus
extern "C" {
#endif
extern const CFStringRef kSecPolicyClient;
#ifdef __cplusplus
}
#endif
