/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreFoundation/CFData.h>
#include <Security/SecBase.h>

typedef struct __SecKeychainItem *SecKeychainItemRef;
typedef uint32_t SecKeychainAttrType;
typedef struct SecKeychainAttribute {
    SecKeychainAttrType tag;
    uint32_t length;
    void *data;
} SecKeychainAttribute;
typedef struct SecKeychainAttributeList {
    uint32_t count;
    SecKeychainAttribute *attr;
} SecKeychainAttributeList;

typedef uint32_t SecItemAttr;
enum {
    kSecAccountItemAttr = 'acct',
    kSecServiceItemAttr = 'svce',
    kSecLabelItemAttr = 'labl',
    kSecGenericItemAttr = 'gena',
    kSecSecurityDomainItemAttr = 'sdmn',
    kSecServerItemAttr = 'srvr',
    kSecAuthenticationTypeItemAttr = 'atyp',
    kSecPortItemAttr = 'port',
    kSecPathItemAttr = 'path',
    kSecProtocolItemAttr = 'ptcl'
};

#ifdef __cplusplus
extern "C" {
#endif
CFTypeID SecKeychainItemGetTypeID(void);
OSStatus SecKeychainItemCreatePersistentReference(SecKeychainItemRef, CFDataRef *);
OSStatus SecKeychainItemCopyFromPersistentReference(CFDataRef, SecKeychainItemRef *);
OSStatus SecKeychainItemDelete(SecKeychainItemRef);
OSStatus SecKeychainItemFreeContent(SecKeychainAttributeList *, void *data);
OSStatus SecKeychainItemModifyContent(SecKeychainItemRef, const SecKeychainAttributeList *, uint32_t length, const void *data);
OSStatus SecKeychainItemModifyAttributesAndData(SecKeychainItemRef, const SecKeychainAttributeList *, uint32_t length, const void *data);
#ifdef __cplusplus
}
#endif
