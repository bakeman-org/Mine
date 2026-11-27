/* SPDX-License-Identifier: MIT */
#import <Foundation/Foundation.h>
#import <Security/Security.h>
#include <stdio.h>
#include <string.h>

#define CHECK(expr) do { \
    if (!(expr)) { fprintf(stderr, "line %d: %s\n", __LINE__, #expr); return 1; } \
} while (0)

static int persistentReference(NSString *op, NSString *account, NSString *file, NSString *secondFile) {
    BOOL internet = [account hasPrefix:@"internet-"] || [account hasPrefix:@"renamed-internet-"];
    id itemClass = (id)(internet ? kSecClassInternetPassword : kSecClassGenericPassword);
    NSDictionary *identity = @{
        (id)kSecClass: itemClass,
        (id)(internet ? kSecAttrServer : kSecAttrService):
            internet ? @"reference.invalid" : @"mine-persistence-probe",
        (id)kSecAttrAccount: account,
    };
    NSData *data = [@"mine-secret-ref" dataUsingEncoding:NSUTF8StringEncoding];
    NSData *updated = [@"mine-secret-ref-updated" dataUsingEncoding:NSUTF8StringEncoding];
    if ([op isEqual:@"ref-add"] || [op isEqual:@"ref-capture"]) {
        NSMutableDictionary *query = [[identity mutableCopy] autorelease];
        query[(id)kSecReturnPersistentRef] = @YES;
        CFTypeRef result = NULL;
        OSStatus status;
        if ([op isEqual:@"ref-add"]) {
            query[(id)kSecValueData] = data;
            status = SecItemAdd((CFDictionaryRef)query, &result);
        } else {
            status = SecItemCopyMatching((CFDictionaryRef)query, &result);
        }
        CHECK(status == errSecSuccess && result && CFGetTypeID(result) == CFDataGetTypeID());
        CHECK([(NSData *)result length] && [(NSData *)result writeToFile:file atomically:YES]);
        CFRelease(result);
        return 0;
    }

    NSData *token = [NSData dataWithContentsOfFile:file];
    CHECK(token.length);
    NSDictionary *selector = @{(id)kSecMatchItemList: @[token]};
    CFTypeRef result = NULL;
    if ([op isEqual:@"ref-stale"]) {
        CHECK(SecItemCopyMatching((CFDictionaryRef)selector, &result) == errSecItemNotFound && !result);
        CHECK(SecItemDelete((CFDictionaryRef)selector) == errSecItemNotFound);
    } else if ([op isEqual:@"ref-list"]) {
        NSData *other = [NSData dataWithContentsOfFile:secondFile];
        CHECK(other.length && ![other isEqual:token]);
        NSDictionary *all = @{
            (id)kSecClass: itemClass, (id)kSecMatchLimit: (id)kSecMatchLimitAll,
            (id)kSecMatchItemList: @[token, other, token], (id)kSecReturnPersistentRef: @YES,
        };
        CHECK(SecItemCopyMatching((CFDictionaryRef)all, &result) == errSecSuccess);
        CHECK([(NSArray *)result count] == 2 &&
              [(NSArray *)result containsObject:token] && [(NSArray *)result containsObject:other]);
        CFRelease(result);
    } else if ([op isEqual:@"ref-delete"]) {
        CHECK(SecItemDelete((CFDictionaryRef)selector) == errSecSuccess);
    } else if ([op isEqual:@"ref-rename"]) {
        NSDictionary *changes = @{
            (id)kSecAttrAccount: [@"renamed-" stringByAppendingString:account],
            (id)kSecValueData: updated,
        };
        CHECK(SecItemUpdate((CFDictionaryRef)identity, (CFDictionaryRef)changes) == errSecSuccess);
    } else {
        NSData *expected = [op isEqual:@"ref-check-renamed"] ? updated :
            [op isEqual:@"ref-check-legacy"] ?
                [@"mine-secret-legacy" dataUsingEncoding:NSUTF8StringEncoding] : data;
        NSDictionary *query = @{
            (id)kSecValuePersistentRef: token, (id)kSecReturnData: @YES,
            (id)kSecReturnPersistentRef: @YES, (id)kSecReturnAttributes: @YES,
        };
        CHECK(SecItemCopyMatching((CFDictionaryRef)query, &result) == errSecSuccess);
        CHECK([[(NSDictionary *)result objectForKey:(id)kSecClass] isEqual:itemClass]);
        CHECK([[(NSDictionary *)result objectForKey:(id)kSecValueData] isEqual:expected]);
        CHECK([[(NSDictionary *)result objectForKey:(id)kSecValuePersistentRef] isEqual:token]);
        CHECK([[(NSDictionary *)result objectForKey:(id)kSecAttrAccount] isEqual:account]);
        CFRelease(result);
        SecKeychainItemRef item = NULL;
        NSDictionary *conversion = @{
            (id)kSecMatchItemList: @[token], (id)kSecReturnRef: @YES,
        };
        CHECK(SecItemCopyMatching((CFDictionaryRef)conversion, &result) == errSecSuccess &&
              CFGetTypeID(result) == SecKeychainItemGetTypeID());
        CFRelease(result);
        CHECK(SecKeychainItemCopyFromPersistentReference((CFDataRef)token, &item) == errSecSuccess &&
              CFGetTypeID(item) == SecKeychainItemGetTypeID());
        CFDataRef converted = NULL;
        CHECK(SecKeychainItemCreatePersistentReference(item, &converted) == errSecSuccess &&
              [(NSData *)converted isEqual:token]);
        CFRelease(converted);
        CHECK(SecItemCopyMatching((CFDictionaryRef)@{
            (id)kSecMatchItemList: @[(id)item], (id)kSecReturnData: @YES,
        }, &result) == errSecSuccess && [(NSData *)result isEqual:expected]);
        CFRelease(result);
        CFRelease(item);
        CHECK(SecItemCopyMatching((CFDictionaryRef)@{
            (id)kSecMatchItemList: @[token], (id)kSecAttrAccount: @"wrong-account",
        }, NULL) == errSecItemNotFound);
    }
    return 0;
}

static int protectedPassword(NSString *operation, NSString *account, NSString *file) {
    BOOL internet = [account hasPrefix:@"internet-"];
    NSDictionary *identity = @{
        (id)kSecClass: (id)(internet ? kSecClassInternetPassword : kSecClassGenericPassword),
        (id)(internet ? kSecAttrServer : kSecAttrService):
            internet ? @"protected.invalid" : @"mine-persistence-probe",
        (id)kSecAttrAccount: account,
        (id)kSecUseDataProtectionKeychain: @YES,
    };
    NSData *password = [@"mine-secret-protected" dataUsingEncoding:NSUTF8StringEncoding];
    if ([operation isEqual:@"protected-add"]) {
        NSMutableDictionary *attributes = [[identity mutableCopy] autorelease];
        attributes[(id)kSecValueData] = password;
        attributes[(id)kSecReturnPersistentRef] = @YES;
        CFTypeRef reference = NULL;
        CHECK(SecItemAdd((CFDictionaryRef)attributes, &reference) == errSecSuccess && reference);
        CHECK([(NSData *)reference writeToFile:file atomically:YES]);
        CFRelease(reference);
        CHECK(SecItemAdd((CFDictionaryRef)attributes, NULL) == errSecDuplicateItem);
        return 0;
    }

    NSData *reference = [NSData dataWithContentsOfFile:file];
    CHECK(reference.length);
    NSDictionary *selector = @{(id)kSecValuePersistentRef: reference};
    CFTypeRef result = NULL;
    if ([operation isEqual:@"protected-missing"]) {
        CHECK(SecItemCopyMatching((CFDictionaryRef)identity, NULL) == errSecItemNotFound);
        CHECK(SecItemCopyMatching((CFDictionaryRef)selector, &result) == errSecItemNotFound && !result);
        CHECK(SecItemDelete((CFDictionaryRef)selector) == errSecItemNotFound);
        return 0;
    }
    if ([operation isEqual:@"protected-update"]) {
        NSDictionary *changes = @{
            (id)kSecAttrAccount: [account stringByAppendingString:@"-updated"],
            (id)kSecAttrLabel: @"Changed label",
        };
        CHECK(SecItemUpdate((CFDictionaryRef)identity, (CFDictionaryRef)changes) == errSecSuccess);
        CHECK(SecItemCopyMatching((CFDictionaryRef)identity, NULL) == errSecItemNotFound);
        return 0;
    }
    if ([operation isEqual:@"protected-delete"]) {
        CHECK(SecItemDelete((CFDictionaryRef)selector) == errSecSuccess);
        return 0;
    }

    CHECK([operation isEqual:@"protected-read"] || [operation isEqual:@"protected-read-updated"]);
    NSMutableDictionary *query = [[identity mutableCopy] autorelease];
    query[(id)kSecValuePersistentRef] = reference;
    query[(id)kSecReturnAttributes] = @YES;
    query[(id)kSecReturnData] = @YES;
    CHECK(SecItemCopyMatching((CFDictionaryRef)query, &result) == errSecSuccess);
    CHECK([[(NSDictionary *)result objectForKey:(id)kSecValueData] isEqual:password]);
    CHECK([[(NSDictionary *)result objectForKey:(id)kSecAttrAccount] isEqual:account]);
    if ([operation isEqual:@"protected-read-updated"])
        CHECK([[(NSDictionary *)result objectForKey:(id)kSecAttrLabel] isEqual:@"Changed label"]);
    CFRelease(result);

    query[(id)kSecUseDataProtectionKeychain] = @NO;
    CHECK(SecItemCopyMatching((CFDictionaryRef)query, &result) == errSecItemNotFound && !result);
    SecKeychainItemRef classic;
    CHECK(SecKeychainItemCopyFromPersistentReference((CFDataRef)reference, &classic) ==
          errSecItemNotFound && !classic);
    return 0;
}

static int classicPassword(NSString *operation, NSString *accountName) {
    static const char service[] = "mine-classic-caf\xc3\xa9.trailing";
    static const uint32_t serviceLength = sizeof(service) - sizeof(".trailing");
    static const char server[] = "classic.example.invalid";
    static const char domain[] = "mine-test-domain";
    static const char path[] = "/test";
    static const uint8_t initial[] = {0x50, 0, 0x97, 0x29};
    static const uint8_t updated[] = {0x51, 0, 0x96, 0x28, 0xff};
    const BOOL internet = [accountName hasPrefix:@"internet-"] ||
                          [accountName hasPrefix:@"renamed-internet-"];
    const char *account = accountName.UTF8String;
    const uint32_t accountLength = (uint32_t)strlen(account);
    SecKeychainItemRef item = NULL;
    if ([operation isEqual:@"classic-add"]) {
        OSStatus status = internet ? SecKeychainAddInternetPassword(NULL,
            sizeof(server)-1, server, sizeof(domain)-1, domain, accountLength, account,
            sizeof(path)-1, path, 8443, kSecProtocolTypeHTTPS, kSecAuthenticationTypeHTTPBasic,
            sizeof(initial), initial, &item) :
            SecKeychainAddGenericPassword(NULL, serviceLength, service, accountLength, account,
                                          sizeof(initial), initial, &item);
        CHECK(status == errSecSuccess && item && CFGetTypeID(item) == SecKeychainItemGetTypeID());
        CFRelease(item);
        status = internet ? SecKeychainAddInternetPassword(NULL,
            sizeof(server)-1, server, sizeof(domain)-1, domain, accountLength, account,
            sizeof(path)-1, path, 8443, kSecProtocolTypeHTTPS, kSecAuthenticationTypeHTTPBasic,
            0, NULL, NULL) :
            SecKeychainAddGenericPassword(NULL, serviceLength, service, accountLength, account, 0, NULL, NULL);
        CHECK(status == errSecDuplicateItem);
        return 0;
    }
    if ([operation isEqual:@"classic-empty"]) {
        CHECK(!internet);
        CHECK(SecKeychainAddGenericPassword(NULL, serviceLength, service, accountLength, account,
                                          0, NULL, &item) == errSecSuccess && item);
        void *data = NULL;
        uint32_t length = UINT32_MAX;
        CHECK(SecKeychainFindGenericPassword(NULL, serviceLength, service, accountLength, account,
                                            &length, &data, NULL) == errSecSuccess && length == 0);
        CHECK(SecKeychainItemFreeContent(NULL, data) == errSecSuccess);
        CHECK(SecKeychainItemDelete(item) == errSecSuccess);
        CFRelease(item);
        return 0;
    }

    const BOOL missing = [operation isEqual:@"classic-missing"];
    uint32_t length = UINT32_MAX;
    void *data = NULL;
    OSStatus status = internet ? SecKeychainFindInternetPassword(NULL,
        sizeof(server)-1, server, sizeof(domain)-1, domain, accountLength, account,
        sizeof(path)-1, path, 8443, kSecProtocolTypeHTTPS, kSecAuthenticationTypeHTTPBasic,
        &length, &data, &item) :
        SecKeychainFindGenericPassword(NULL, serviceLength, service, accountLength, account,
                                       &length, &data, &item);
    if (missing) {
        CHECK(status == errSecItemNotFound && !item && !data && length == 0);
        return 0;
    }
    if ([operation isEqual:@"classic-locked"]) {
        CHECK(status == errSecInteractionNotAllowed && !item && !data && length == 0);
        return 0;
    }
    CHECK(status == errSecSuccess && item && data);
    CHECK(CFGetTypeID(item) == SecKeychainItemGetTypeID());
    const BOOL renamed = [accountName hasPrefix:@"renamed-"];
    CHECK(length == (renamed ? sizeof(updated) : sizeof(initial)));
    CHECK(!memcmp(data, renamed ? updated : initial, length));
    CHECK(SecKeychainItemFreeContent(NULL, data) == errSecSuccess);
    if ([operation isEqual:@"classic-change"]) {
        NSString *newAccount = [@"renamed-" stringByAppendingString:accountName];
        const char *name = newAccount.UTF8String;
        SecKeychainAttribute attr = { kSecAccountItemAttr, (uint32_t)strlen(name), (void *)name };
        const SecKeychainAttributeList attrs = { 1, &attr };
        CHECK(SecKeychainItemModifyAttributesAndData(item, &attrs, 0, NULL) == errSecSuccess);
        CHECK(SecKeychainItemModifyContent(item, NULL, sizeof(updated), updated) == errSecSuccess);
    } else if ([operation isEqual:@"classic-delete"]) {
        CHECK(SecKeychainItemDelete(item) == errSecSuccess);
        CHECK(SecKeychainItemDelete(item) == errSecInvalidItemRef);
    } else {
        NSMutableDictionary *query = [NSMutableDictionary dictionary];
        query[(id)kSecClass] = (id)(internet ? kSecClassInternetPassword : kSecClassGenericPassword);
        query[(id)kSecAttrAccount] = accountName;
        if (internet) {
            query[(id)kSecAttrServer] = [NSString stringWithUTF8String:server];
            query[(id)kSecAttrPort] = @8443;
            query[(id)kSecAttrProtocol] = (id)kSecAttrProtocolHTTPS;
            query[(id)kSecAttrAuthenticationType] = (id)kSecAttrAuthenticationTypeHTTPBasic;
        } else {
            query[(id)kSecAttrService] = @"mine-classic-caf\xc3\xa9";
        }
        query[(id)kSecReturnData] = @YES;
        CFTypeRef result = NULL;
        CHECK(SecItemCopyMatching((CFDictionaryRef)query, &result) == errSecSuccess);
        CHECK([(NSData *)result isEqual:[NSData dataWithBytes:updated length:sizeof(updated)]]);
        CFRelease(result);
    }
    CFRelease(item);
    return 0;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        CHECK(argc >= 3);
        NSString *account = [NSString stringWithUTF8String:argv[2]];
        NSString *op = [NSString stringWithUTF8String:argv[1]];
        if ([op hasPrefix:@"ref-"]) {
            CHECK(argc == ([op isEqual:@"ref-list"] ? 5 : 4));
            return persistentReference(op, account, [NSString stringWithUTF8String:argv[3]],
                                       argc == 5 ? [NSString stringWithUTF8String:argv[4]] : nil);
        }
        if ([op hasPrefix:@"protected-"]) {
            CHECK(argc == 4);
            return protectedPassword(op, account, [NSString stringWithUTF8String:argv[3]]);
        }
        CHECK(argc == 3);
        if ([op hasPrefix:@"classic-"]) return classicPassword(op, account);
        NSMutableDictionary *query = [@{
            (id)kSecClass: (id)kSecClassGenericPassword,
            (id)kSecAttrService: @"mine-persistence-probe",
            (id)kSecAttrAccount: account,
        } mutableCopy];
        NSArray *payloads = @[ @"mine-secret-first", @"mine-secret-updated", @"mine-secret-legacy" ];
        if ([op isEqual:@"add"]) {
            query[(id)kSecValueData] = [payloads[0] dataUsingEncoding:NSUTF8StringEncoding];
            CHECK(SecItemAdd((CFDictionaryRef)query, NULL) == errSecSuccess);
            CHECK(SecItemAdd((CFDictionaryRef)query, NULL) == errSecDuplicateItem);
        } else if ([op isEqual:@"update"]) {
            NSDictionary *update = @{
                (id)kSecValueData: [payloads[1] dataUsingEncoding:NSUTF8StringEncoding]
            };
            CHECK(SecItemUpdate((CFDictionaryRef)query, (CFDictionaryRef)update) == errSecSuccess);
        } else if ([op isEqual:@"rename"] || [op isEqual:@"rename-duplicate"]) {
            NSDictionary *update = @{
                (id)kSecAttrAccount: [@"renamed-" stringByAppendingString:account],
                (id)kSecValueData: [payloads[1] dataUsingEncoding:NSUTF8StringEncoding]
            };
            OSStatus expected = [op isEqual:@"rename"] ? errSecSuccess : errSecDuplicateItem;
            CHECK(SecItemUpdate((CFDictionaryRef)query, (CFDictionaryRef)update) == expected);
        } else if ([op isEqual:@"rename-internet"]) {
            NSDictionary *internet = @{
                (id)kSecClass: (id)kSecClassInternetPassword,
                (id)kSecAttrServer: @"fixture.invalid", (id)kSecAttrAccount: account,
                (id)kSecAttrPort: @443,
                (id)kSecAttrProtocol: (id)kSecAttrProtocolHTTPS
            };
            CHECK(SecItemAdd((CFDictionaryRef)internet, NULL) == errSecSuccess);
            NSDictionary *replacement = @{
                (id)kSecAttrServer: @"renamed.invalid", (id)kSecAttrPort: @8443,
                (id)kSecValueData: [payloads[1] dataUsingEncoding:NSUTF8StringEncoding]
            };
            CHECK(SecItemUpdate((CFDictionaryRef)internet, (CFDictionaryRef)replacement) == errSecSuccess);
            CHECK(SecItemCopyMatching((CFDictionaryRef)internet, NULL) == errSecItemNotFound);
            NSMutableDictionary *renamed = [[internet mutableCopy] autorelease];
            renamed[(id)kSecAttrServer] = @"renamed.invalid";
            renamed[(id)kSecAttrPort] = @8443;
            renamed[(id)kSecReturnAttributes] = @YES;
            renamed[(id)kSecReturnData] = @YES;
            CFTypeRef result = NULL;
            CHECK(SecItemCopyMatching((CFDictionaryRef)renamed, &result) == errSecSuccess);
            CHECK([[(NSDictionary *)result objectForKey:(id)kSecAttrPort] isEqual:@8443]);
            CHECK([[(NSDictionary *)result objectForKey:(id)kSecValueData] isEqual:replacement[(id)kSecValueData]]);
            CFRelease(result);
            [renamed removeObjectForKey:(id)kSecReturnAttributes];
            [renamed removeObjectForKey:(id)kSecReturnData];
            CHECK(SecItemDelete((CFDictionaryRef)renamed) == errSecSuccess);
        } else if ([op isEqual:@"delete"]) {
            CHECK(SecItemDelete((CFDictionaryRef)query) == errSecSuccess);
        } else {
            query[(id)kSecReturnData] = @YES;
            CFTypeRef result = NULL;
            OSStatus status = SecItemCopyMatching((CFDictionaryRef)query, &result);
            if ([op isEqual:@"missing"]) {
                CHECK(status == errSecItemNotFound && result == NULL);
            } else if ([op isEqual:@"corrupt"]) {
                CHECK(status == errSecDecode && result == NULL);
            } else if ([op isEqual:@"unavailable"]) {
                CHECK(status == errSecNotAvailable && result == NULL);
            } else {
                int index = [op intValue];
                CHECK(index >= 0 && index < (int)payloads.count);
                CHECK(status == errSecSuccess && result != NULL);
                CHECK([(NSData *)result isEqual:[payloads[index] dataUsingEncoding:NSUTF8StringEncoding]]);
                CFRelease(result);
            }
        }
        [query release];
        return 0;
    }
}
