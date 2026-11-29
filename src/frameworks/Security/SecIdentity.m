/* SPDX-License-Identifier: MIT -- owned RSA/EC identities and PKCS#12 values. */
#include "MineSecureTransport.h"
#import <Foundation/Foundation.h>
#include <Security/SecIdentity.h>
#include <Security/SecImportExport.h>
#include <Security/SecPolicy.h>
#include <Security/SecTrust.h>
#include <mbedtls/pk.h>
#include <mbedtls/x509_crt.h>
#include <mine/trust_abi.h>
#include <stdlib.h>
#include <string.h>

const CFStringRef kSecImportExportPassphrase = CFSTR("passphrase");
const CFStringRef kSecImportExportKeychain = CFSTR("keychain");
const CFStringRef kSecImportExportAccess = CFSTR("access");
const CFStringRef kSecImportItemIdentity = CFSTR("identity");
const CFStringRef kSecImportItemCertChain = CFSTR("chain");
const CFStringRef kSecImportItemTrust = CFSTR("trust");
const CFStringRef kSecImportItemLabel = CFSTR("label");
const CFStringRef kSecImportItemKeyID = CFSTR("keyid");

@interface MineSecIdentity : NSObject {
  @public
    SecKeyRef key;
    NSArray *certificates;
}
@end
@implementation MineSecIdentity
- (void)dealloc {
    if (key)
        CFRelease(key);
    [certificates release];
    [super dealloc];
}
@end
void mineSecClear(void *bytes, size_t length) {
    volatile unsigned char *p = bytes;
    while (length--)
        *p++ = 0;
}
static MineSecIdentity *identityObject(SecIdentityRef reference) {
    id value = (id)reference;
    return [value isKindOfClass:MineSecIdentity.class] ? value : nil;
}
CFTypeID SecIdentityGetTypeID(void) {
    return (CFTypeID)MineSecIdentity.class;
}
OSStatus SecIdentityCopyCertificate(SecIdentityRef reference, SecCertificateRef *certificate) {
    if (!certificate)
        return errSecParam;
    *certificate = NULL;
    MineSecIdentity *value = identityObject(reference);
    if (!value || !value->certificates.count)
        return errSecParam;
    *certificate = (SecCertificateRef)CFRetain((CFTypeRef)value->certificates[0]);
    return 0;
}
OSStatus SecIdentityCopyPrivateKey(SecIdentityRef reference, SecKeyRef *key) {
    if (!key)
        return errSecParam;
    *key = NULL;
    MineSecIdentity *value = identityObject(reference);
    if (!value)
        return errSecParam;
    *key = (SecKeyRef)CFRetain(value->key);
    return 0;
}
NSArray *mineSecIdentityCertificates(SecIdentityRef reference) {
    MineSecIdentity *value = identityObject(reference);
    return value ? value->certificates : nil;
}
SecKeyRef mineSecIdentityPrivateKey(SecIdentityRef reference) {
    MineSecIdentity *value = identityObject(reference);
    return value ? value->key : NULL;
}
static uint32_t read32(const unsigned char *p) {
    return p[0] | (uint32_t)p[1] << 8 | (uint32_t)p[2] << 16 | (uint32_t)p[3] << 24;
}
static int randomBytes(void *context, unsigned char *bytes, size_t length) {
    (void)context;
    arc4random_buf(bytes, length);
    return 0;
}
OSStatus mineSecIdentityReadPacket(const void *packet, uint64_t length, uint64_t keyLength,
                                   uint32_t count, SecIdentityRef *identity) {
    if (!identity)
        return errSecParam;
    *identity = NULL;
    if (!packet || !keyLength || keyLength >= length || !count || count > (length - keyLength) / 8)
        return errSecDecode;
    const unsigned char *bytes = packet;
    NSMutableArray *certificates = [NSMutableArray array];
    uint64_t offset = keyLength;
    for (uint32_t i = 0; i < count; i++) {
        if (length - offset < 8)
            return errSecDecode;
        uint32_t n = read32(bytes + offset), flags = read32(bytes + offset + 4);
        offset += 8;
        if (!n || n > length - offset || flags != (i ? 0u : 1u))
            return errSecDecode;
        CFDataRef der = CFDataCreate(NULL, bytes + offset, n);
        SecCertificateRef certificate = der ? SecCertificateCreateWithData(NULL, der) : NULL;
        if (der)
            CFRelease(der);
        if (!certificate)
            return errSecDecode;
        [certificates addObject:(id)certificate];
        CFRelease(certificate);
        offset += n;
    }
    if (offset != length)
        return errSecDecode;
    mbedtls_x509_crt leaf;
    mbedtls_pk_context key;
    mbedtls_x509_crt_init(&leaf);
    mbedtls_pk_init(&key);
    CFDataRef der = SecCertificateCopyData((SecCertificateRef)certificates[0]);
    int status = mbedtls_x509_crt_parse_der(&leaf, CFDataGetBytePtr(der), CFDataGetLength(der));
    CFRelease(der);
    if (!status)
        status = mbedtls_pk_parse_key(&key, packet, keyLength, NULL, 0, randomBytes, NULL);
    if (!status)
        status = mbedtls_pk_check_pair(&leaf.pk, &key, randomBytes, NULL);
    mbedtls_pk_free(&key);
    mbedtls_x509_crt_free(&leaf);
    if (status)
        return errSecDecode;
    OSStatus result = 0;
    SecKeyRef owned = mineSecKeyCreatePrivateDER(packet, keyLength, &result);
    if (!owned)
        return result;
    MineSecIdentity *value = [MineSecIdentity new];
    if (!value) {
        CFRelease(owned);
        return errSecAllocate;
    }
    value->key = owned;
    value->certificates = [certificates copy];
    *identity = (SecIdentityRef)value;
    return 0;
}
NSMutableData *mineSecIdentityCopyPacket(SecIdentityRef reference, uint64_t *keyLength,
                                         uint32_t *count) {
    MineSecIdentity *value = identityObject(reference);
    if (!value || !keyLength || !count)
        return nil;
    NSMutableData *key = mineSecKeyCopyPrivateDER(value->key);
    if (!key)
        return nil;
    *keyLength = key.length;
    *count = (uint32_t)value->certificates.count;
    NSMutableArray *certificates = [NSMutableArray array];
    size_t total = key.length;
    NSMutableData *packet = nil;
    for (id item in value->certificates) {
        CFDataRef der = SecCertificateCopyData((SecCertificateRef)item);
        CFIndex n = der ? CFDataGetLength(der) : 0;
        if (n <= 0 || (uint64_t)n > UINT32_MAX || (uint64_t)n > SIZE_MAX - total - 8) {
            if (der)
                CFRelease(der);
            goto done;
        }
        total += 8 + (size_t)n;
        [certificates addObject:(id)der];
        CFRelease(der);
    }
    packet = [[NSMutableData alloc] initWithLength:total];
    if (!packet)
        goto done;
    uint8_t *bytes = packet.mutableBytes;
    memcpy(bytes, key.bytes, key.length);
    size_t offset = key.length;
    for (NSUInteger i = 0; i < certificates.count; i++) {
        NSData *der = certificates[i];
        uint32_t n = (uint32_t)der.length;
        for (unsigned j = 0; j < 4; j++)
            bytes[offset + j] = n >> (8 * j);
        bytes[offset + 4] = i ? 0 : 1;
        offset += 8;
        memcpy(bytes + offset, der.bytes, der.length);
        offset += der.length;
    }
done:
    mineSecClear(key.mutableBytes, key.length);
    [key release];
    return packet;
}
OSStatus SecPKCS12Import(CFDataRef encoded, CFDictionaryRef rawOptions, CFArrayRef *items) {
    if (!items)
        return errSecParam;
    *items = NULL;
    if (![(id)encoded isKindOfClass:NSData.class] || !CFDataGetLength(encoded) ||
        (rawOptions && ![(id)rawOptions isKindOfClass:NSDictionary.class]))
        return errSecParam;
    NSDictionary *options = (NSDictionary *)rawOptions;
    id password = options[(id)kSecImportExportPassphrase];
    if (password && ![password isKindOfClass:NSString.class])
        return errSecParam;
    if (options[(id)kSecImportExportAccess])
        return errSecUnimplemented;
    NSData *pass = [(password ?: @"") dataUsingEncoding:NSUTF8StringEncoding];
    if (!pass)
        return errSecParam;
    struct mine_pkcs12_request request = {
        sizeof(request), 0,          CFDataGetBytePtr(encoded), (uint64_t)CFDataGetLength(encoded),
        pass.bytes,      pass.length};
    struct mine_pkcs12_result result = {0};
    void *packet = NULL;
    OSStatus status = mine_host_pkcs12_decode(&request, &result, &packet);
    SecIdentityRef identity = NULL;
    if (!status && (result.size != sizeof(result) || result.reserved || !packet ||
                    (result.key_type != 1 && result.key_type != 2)))
        status = errSecDecode;
    if (!status)
        status = mineSecIdentityReadPacket(packet, result.packet_size, result.key_bytes,
                                           result.certificate_count, &identity);
    if (packet) {
        mineSecClear(packet, result.packet_size);
        free(packet);
    }
    if (status)
        return status;
    id keychain = options[(id)kSecImportExportKeychain];
    if (keychain)
        status = mineSecKeychainStoreIdentity((SecKeychainRef)keychain, identity);
    if (status) {
        CFRelease(identity);
        return status;
    }
    NSArray *chain = mineSecIdentityCertificates(identity);
    SecPolicyRef policy = SecPolicyCreateBasicX509();
    SecTrustRef trust = NULL;
    status =
        policy ? SecTrustCreateWithCertificates((CFArrayRef)chain, policy, &trust) : errSecAllocate;
    if (policy)
        CFRelease(policy);
    if (status) {
        CFRelease(identity);
        return status;
    }
    NSMutableDictionary *item = [NSMutableDictionary dictionaryWithDictionary:@{
        (id)kSecImportItemIdentity : (id)identity,
        (id)kSecImportItemCertChain : chain,
        (id)kSecImportItemTrust : (id)trust
    }];
    CFStringRef label = SecCertificateCopySubjectSummary((SecCertificateRef)chain[0]);
    if (label) {
        item[(id)kSecImportItemLabel] = (id)label;
        CFRelease(label);
    }
    *items = (CFArrayRef)[@[ item ] copy];
    CFRelease(trust);
    CFRelease(identity);
    return 0;
}

OSStatus SecIdentityCopyPreferred(CFStringRef name, SecCertificateRef preferred, CFArrayRef chain) {
    (void)preferred; (void)chain;
    if (!name) return errSecParam;
    return errSecItemNotFound;
}
