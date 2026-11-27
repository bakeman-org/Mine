/* SPDX-License-Identifier: MIT -- synchronous public SecItem backed by real host IO. */
#import <Foundation/Foundation.h>
#import "MineSecItemPacket.h"
#import "MineSecureTransport.h"
#include <Security/SecKeychain.h>
#include <stdlib.h>
#include <string.h>
static OSStatus perform(uint32_t op,CFDictionaryRef query,CFDictionaryRef updates,CFTypeRef *result){
    if(result)*result=NULL;
    @autoreleasepool{
        CFDataRef packet=NULL;uint32_t flags=0;OSStatus status=mineSecEncodeRequest(op,query,updates,&packet,&flags);if(status)return status;
        uint64_t lease=0,size=0;
        @try{
            status=mineSecHostStatus(mine_host_secret_request([(NSData *)packet bytes],[(NSData *)packet length],&lease,&size));
            if(status||!lease)return status;
            if(size>NSUIntegerMax)return errSecAllocate;void *bytes=size?malloc((size_t)size):NULL;if(size&&!bytes)return errSecAllocate;
            @try{
                status=mineSecHostStatus(mine_host_secret_copy_result(lease,bytes,size));
                if(!status){NSData *data=[NSData dataWithBytes:bytes length:(NSUInteger)size];status=mineSecDecodeResult((CFDataRef)data,flags,result);}
            }@finally{free(bytes);}
            return status;
        }@finally{if(lease)mine_host_secret_release_result(lease);CFRelease(packet);}
    }
}
OSStatus SecItemCopyMatching(CFDictionaryRef query,CFTypeRef *result){BOOL handled=NO;OSStatus status=mineSecKeychainCopyMatching(query,result,&handled);return handled?status:perform(MINE_SECRET_COPY,query,NULL,result);}
OSStatus SecItemAdd(CFDictionaryRef attributes,CFTypeRef *result){return perform(MINE_SECRET_ADD,attributes,NULL,result);}
OSStatus SecItemUpdate(CFDictionaryRef query,CFDictionaryRef updates){return perform(MINE_SECRET_UPDATE,query,updates,NULL);}
OSStatus SecItemDelete(CFDictionaryRef query){return perform(MINE_SECRET_DELETE,query,NULL,NULL);}

static OSStatus setPasswordText(NSMutableDictionary *attributes, CFStringRef key,
                                const char *bytes, uint32_t length) {
    if (!length) {
        attributes[(id)key] = @"";
        return errSecSuccess;
    }
    if (!bytes || memchr(bytes, 0, length)) return errSecParam;
    NSString *value = [[[NSString alloc] initWithBytes:bytes length:length
                                              encoding:NSUTF8StringEncoding] autorelease];
    if (!value) return errSecParam;
    attributes[(id)key] = value;
    return errSecSuccess;
}

static OSStatus setPasswordCode(NSMutableDictionary *attributes, CFStringRef key, uint32_t code) {
    if (!code) return setPasswordText(attributes, key, NULL, 0);
    if (key == kSecAttrAuthenticationType) code = __builtin_bswap32(code);
    uint8_t bytes[] = {code >> 24, code >> 16, code >> 8, code};
    return setPasswordText(attributes, key, (const char *)bytes, sizeof(bytes));
}

static OSStatus addPassword(NSMutableDictionary *attributes, uint32_t length, const void *password,
                            SecKeychainItemRef *item) {
    if (length && !password) return errSecParam;
    attributes[(id)kSecValueData] = [NSData dataWithBytes:password length:length];
    if (item) attributes[(id)kSecReturnRef] = @YES;
    return SecItemAdd((CFDictionaryRef)attributes, (CFTypeRef *)item);
}

static OSStatus findPassword(NSMutableDictionary *query, uint32_t *length, void **password,
                             SecKeychainItemRef *item) {
    const BOOL wantData = length || password;
    if (wantData) query[(id)kSecReturnData] = @YES;
    if (item) query[(id)kSecReturnRef] = @YES;
    CFTypeRef result = NULL;
    OSStatus status = SecItemCopyMatching((CFDictionaryRef)query, &result);
    if (status) return status;
    if (!result) return wantData || item ? errSecDecode : errSecSuccess;
    NSDictionary *both = wantData && item ? (NSDictionary *)result : nil;
    if (wantData) {
        NSData *data = both ? both[(id)kSecValueData] : (NSData *)result;
        if (data.length > UINT32_MAX) {
            CFRelease(result);
            return errSecDataTooLarge;
        }
        if (password && data.length) {
            void *copy = malloc(data.length);
            if (!copy) {
                CFRelease(result);
                return errSecAllocate;
            }
            memcpy(copy, data.bytes, data.length);
            *password = copy;
        }
        if (length) *length = (uint32_t)data.length;
    }
    if (item) *item = (SecKeychainItemRef)CFRetain(both ? (CFTypeRef)both[(id)kSecValueRef] : result);
    CFRelease(result);
    return errSecSuccess;
}

static OSStatus setGenericPasswordAttributes(NSMutableDictionary *query,
    uint32_t serviceLength, const char *service, uint32_t accountLength, const char *account) {
    query[(id)kSecClass] = (id)kSecClassGenericPassword;
    OSStatus status = serviceLength ? setPasswordText(query, kSecAttrService, service, serviceLength) : 0;
    if (!status && accountLength) status = setPasswordText(query, kSecAttrAccount, account, accountLength);
    return status;
}

OSStatus SecKeychainAddGenericPassword(SecKeychainRef keychain, uint32_t serviceLength, const char *service,
    uint32_t accountLength, const char *account, uint32_t passwordLength, const void *password,
    SecKeychainItemRef *item) {
    if (item) *item = NULL;
    if (keychain) return errSecUnimplemented;
    @autoreleasepool {
        NSMutableDictionary *attributes = [NSMutableDictionary dictionary];
        OSStatus status = setGenericPasswordAttributes(attributes, serviceLength, service, accountLength, account);
        if (status) return status;
        if (serviceLength) attributes[(id)kSecAttrLabel] = attributes[(id)kSecAttrService];
        return addPassword(attributes, passwordLength, password, item);
    }
}

OSStatus SecKeychainFindGenericPassword(CFTypeRef keychainOrArray, uint32_t serviceLength, const char *service,
    uint32_t accountLength, const char *account, uint32_t *passwordLength, void **password,
    SecKeychainItemRef *item) {
    if (item) *item = NULL;
    if (passwordLength) *passwordLength = 0;
    if (password) *password = NULL;
    if (keychainOrArray) return errSecUnimplemented;
    @autoreleasepool {
        NSMutableDictionary *query = [NSMutableDictionary dictionary];
        OSStatus status = setGenericPasswordAttributes(query, serviceLength, service, accountLength, account);
        return status ? status : findPassword(query, passwordLength, password, item);
    }
}

static OSStatus setInternetPasswordAttributes(NSMutableDictionary *query, BOOL adding,
    uint32_t serverLength, const char *server, uint32_t domainLength, const char *domain,
    uint32_t accountLength, const char *account, uint32_t pathLength, const char *path,
    uint16_t port, SecProtocolType protocol, SecAuthenticationType authentication) {
    query[(id)kSecClass] = (id)kSecClassInternetPassword;
    const struct { CFStringRef key; uint32_t length; const char *text; } text[] = {
        {kSecAttrServer, serverLength, server}, {kSecAttrSecurityDomain, domainLength, domain},
        {kSecAttrAccount, accountLength, account}, {kSecAttrPath, pathLength, path},
    };
    for (size_t i = 0; i < sizeof(text) / sizeof(*text); ++i) {
        if (!text[i].length) continue;
        OSStatus status = setPasswordText(query, text[i].key, text[i].text, text[i].length);
        if (status) return status;
    }
    if (port) query[(id)kSecAttrPort] = @(port);
    OSStatus status = protocol ? setPasswordCode(query, kSecAttrProtocol, protocol) : errSecSuccess;
    if (!status && (adding || authentication))
        status = setPasswordCode(query, kSecAttrAuthenticationType, authentication);
    return status;
}

OSStatus SecKeychainAddInternetPassword(SecKeychainRef keychain, uint32_t serverLength, const char *server,
    uint32_t domainLength, const char *domain, uint32_t accountLength, const char *account,
    uint32_t pathLength, const char *path, uint16_t port, SecProtocolType protocol,
    SecAuthenticationType authentication, uint32_t passwordLength, const void *password,
    SecKeychainItemRef *item) {
    if (item) *item = NULL;
    if (keychain) return errSecUnimplemented;
    @autoreleasepool {
        NSMutableDictionary *attributes = [NSMutableDictionary dictionary];
        OSStatus status = setInternetPasswordAttributes(attributes, YES, serverLength, server,
            domainLength, domain, accountLength, account, pathLength, path, port, protocol, authentication);
        if (status) return status;
        if (serverLength) attributes[(id)kSecAttrLabel] = attributes[(id)kSecAttrServer];
        return addPassword(attributes, passwordLength, password, item);
    }
}

OSStatus SecKeychainFindInternetPassword(CFTypeRef keychainOrArray, uint32_t serverLength, const char *server,
    uint32_t domainLength, const char *domain, uint32_t accountLength, const char *account,
    uint32_t pathLength, const char *path, uint16_t port, SecProtocolType protocol,
    SecAuthenticationType authentication, uint32_t *passwordLength, void **password,
    SecKeychainItemRef *item) {
    if (item) *item = NULL;
    if (passwordLength) *passwordLength = 0;
    if (password) *password = NULL;
    if (keychainOrArray) return errSecUnimplemented;
    @autoreleasepool {
        NSMutableDictionary *query = [NSMutableDictionary dictionary];
        OSStatus status = setInternetPasswordAttributes(query, NO, serverLength, server,
            domainLength, domain, accountLength, account, pathLength, path, port, protocol, authentication);
        return status ? status : findPassword(query, passwordLength, password, item);
    }
}

static OSStatus keychainItemStatus(OSStatus status) {
    return status == errSecItemNotFound ? errSecInvalidItemRef : status;
}

OSStatus SecKeychainItemDelete(SecKeychainItemRef item) {
    if (!item || CFGetTypeID(item) != SecKeychainItemGetTypeID()) return errSecInvalidItemRef;
    @autoreleasepool {
        return keychainItemStatus(SecItemDelete((CFDictionaryRef)@{
            (id)kSecValueRef: (id)item, (id)kSecUseDataProtectionKeychain: @NO,
        }));
    }
}

OSStatus SecKeychainItemFreeContent(SecKeychainAttributeList *attributes, void *data) {
    if (attributes && attributes->count && !attributes->attr) return errSecParam;
    for (uint32_t i = 0; attributes && i < attributes->count; ++i)
        free(attributes->attr[i].data);
    free(data);
    return errSecSuccess;
}

static OSStatus setPasswordAttribute(NSMutableDictionary *updates, const SecKeychainAttribute *attr) {
    if (attr->length && !attr->data) return errSecParam;
    CFStringRef key;
    switch (attr->tag) {
        case kSecAccountItemAttr: key = kSecAttrAccount; break;
        case kSecServiceItemAttr: key = kSecAttrService; break;
        case kSecLabelItemAttr: key = kSecAttrLabel; break;
        case kSecServerItemAttr: key = kSecAttrServer; break;
        case kSecSecurityDomainItemAttr: key = kSecAttrSecurityDomain; break;
        case kSecPathItemAttr: key = kSecAttrPath; break;
        case kSecProtocolItemAttr:
        case kSecAuthenticationTypeItemAttr: {
            uint32_t code;
            if (attr->length != sizeof(code)) return errSecParam;
            memcpy(&code, attr->data, sizeof(code));
            return setPasswordCode(updates, attr->tag == kSecProtocolItemAttr ?
                kSecAttrProtocol : kSecAttrAuthenticationType, code);
        }
        case kSecPortItemAttr: {
            uint32_t port;
            if (attr->length == sizeof(uint16_t)) {
                uint16_t value;
                memcpy(&value, attr->data, sizeof(value));
                port = value;
            } else if (attr->length == sizeof(port)) {
                memcpy(&port, attr->data, sizeof(port));
                if (port > UINT16_MAX) return errSecParam;
            } else {
                return errSecParam;
            }
            updates[(id)kSecAttrPort] = @(port);
            return errSecSuccess;
        }
        case kSecGenericItemAttr:
            updates[(id)kSecAttrGeneric] = [NSData dataWithBytes:attr->data length:attr->length];
            return errSecSuccess;
        default:
            return errSecNoSuchAttr;
    }
    return setPasswordText(updates, key, attr->data, attr->length);
}

OSStatus SecKeychainItemModifyAttributesAndData(SecKeychainItemRef item,
    const SecKeychainAttributeList *attributes, uint32_t length, const void *data) {
    if (!item || CFGetTypeID(item) != SecKeychainItemGetTypeID()) return errSecInvalidItemRef;
    if ((length && !data) || (attributes && attributes->count && !attributes->attr)) return errSecParam;
    @autoreleasepool {
        NSMutableDictionary *updates = [NSMutableDictionary dictionary];
        if (data) updates[(id)kSecValueData] = [NSData dataWithBytes:data length:length];
        for (uint32_t i = 0; attributes && i < attributes->count; ++i) {
            OSStatus status = setPasswordAttribute(updates, &attributes->attr[i]);
            if (status) return status;
        }
        CFDictionaryRef query = (CFDictionaryRef)@{
            (id)kSecValueRef: (id)item, (id)kSecUseDataProtectionKeychain: @NO,
        };
        return keychainItemStatus(updates.count ? SecItemUpdate(query, (CFDictionaryRef)updates) :
                                                   SecItemCopyMatching(query, NULL));
    }
}

OSStatus SecKeychainItemModifyContent(SecKeychainItemRef item, const SecKeychainAttributeList *attributes,
    uint32_t length, const void *data) {
    return SecKeychainItemModifyAttributesAndData(item, attributes, length, data);
}
