/* SPDX-License-Identifier: MIT -- system trust settings from the shared verifier. */
#import <Foundation/Foundation.h>
#include <Security/SecTrustSettings.h>
#include <Security/SecPolicy.h>
#include <mine/trust_abi.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>

static NSArray *systemCertificates;
static NSDictionary *systemSettings;
static OSStatus systemStatus;
static uint32_t read32(const uint8_t *bytes) {
    uint32_t value;
    memcpy(&value, bytes, sizeof(value));
    return value;
}
static NSDictionary *policySetting(BOOL server, uint32_t flags) {
    SecPolicyRef policy = SecPolicyCreateSSL(server, NULL);
    if (!policy) return nil;
    BOOL deny = flags & (server ? MINE_TRUST_ANCHOR_DENY_TLS_SERVER :
                                  MINE_TRUST_ANCHOR_DENY_TLS_CLIENT);
    uint32_t result = deny ? kSecTrustSettingsResultDeny :
        (flags & MINE_TRUST_CERT_ROOT) ? kSecTrustSettingsResultTrustRoot :
                                        kSecTrustSettingsResultTrustAsRoot;
    NSDictionary *setting = @{(id)kSecTrustSettingsPolicy:(id)policy,
                               (id)kSecTrustSettingsResult:@(result)};
    CFRelease(policy);
    return setting;
}
static void initializeSystemSettings(void) {
    // Match the process snapshot retained by the common verifier, and avoid
    // reimporting every root on each individual trust-settings query.

    struct mine_trust_result result = {0};
    void *packet = NULL;
    systemStatus = mine_host_trust_copy_anchors(&result, &packet);
    if (systemStatus) { free(packet); return; }
    if (result.size != sizeof(result) || result.reserved || result.failures ||
        result.native_error || result.error_depth ||
        (result.packet_size && !packet) || result.packet_size > SIZE_MAX) {
        free(packet); systemStatus = errSecDecode; return;
    }
    @autoreleasepool {
        NSMutableArray *certificates = [NSMutableArray array];
        NSMutableDictionary *settings = [NSMutableDictionary dictionary];
        const uint8_t *bytes = packet;
        size_t offset = 0;
        for (uint32_t i = 0; i < result.certificate_count; ++i) {
            if (offset > result.packet_size || result.packet_size - offset < 8) {
                systemStatus = errSecDecode; break;
            }
            uint32_t length = read32(bytes + offset), flags = read32(bytes + offset + 4);
            offset += 8;
            if (!length || length > result.packet_size - offset || !(flags & MINE_TRUST_CERT_ANCHOR) ||
                (flags & ~127u)) {
                systemStatus = errSecDecode; break;
            }
            NSData *der = [NSData dataWithBytes:bytes + offset length:length];
            offset += length;
            SecCertificateRef certificate = SecCertificateCreateWithData(NULL, (CFDataRef)der);
            if (!certificate) { systemStatus = errSecDecode; break; }
            [certificates addObject:(id)certificate];
            CFRelease(certificate);
            NSMutableArray *constraints = [NSMutableArray array];
            if (!(flags & MINE_TRUST_ANCHOR_UNRESTRICTED)) {
                if (flags & (MINE_TRUST_ANCHOR_TLS_SERVER | MINE_TRUST_ANCHOR_DENY_TLS_SERVER)) {
                    NSDictionary *setting = policySetting(YES, flags);
                    if (!setting) { systemStatus = errSecAllocate; break; }
                    [constraints addObject:setting];
                }
                if (flags & (MINE_TRUST_ANCHOR_TLS_CLIENT | MINE_TRUST_ANCHOR_DENY_TLS_CLIENT)) {
                    NSDictionary *setting = policySetting(NO, flags);
                    if (!setting) { systemStatus = errSecAllocate; break; }
                    [constraints addObject:setting];
                }
                // Empty means unrestricted trust: unsupported purposes
                // must never be converted into that grant.
                if (!constraints.count) continue;
            }
            [settings setObject:[[constraints copy] autorelease] forKey:der];
        }
        if (!systemStatus && offset != result.packet_size) systemStatus = errSecDecode;
        if (!systemStatus) {
            systemCertificates = [certificates copy];
            systemSettings = [settings copy];
        }
    }
    free(packet);
}
static OSStatus loadSystemSettings(void) {
    static pthread_once_t once = PTHREAD_ONCE_INIT;
    pthread_once(&once, initializeSystemSettings);
    return systemStatus;
}
OSStatus SecTrustSettingsCopyCertificates(SecTrustSettingsDomain domain, CFArrayRef *result) {
    if (!result) return errSecParam;
    *result = NULL;
    if (domain > kSecTrustSettingsDomainSystem) return errSecParam;
    if (domain != kSecTrustSettingsDomainSystem) return errSecNoTrustSettings;
    OSStatus status = loadSystemSettings();
    if (status) return status;
    if (!systemCertificates.count) return errSecNoTrustSettings;
    *result = (CFArrayRef)[systemCertificates copy];
    return *result ? errSecSuccess : errSecAllocate;
}
OSStatus SecTrustSettingsCopyTrustSettings(SecCertificateRef certificate,
    SecTrustSettingsDomain domain, CFArrayRef *result) {
    if (!result) return errSecParam;
    *result = NULL;
    if (!certificate || CFGetTypeID(certificate) != SecCertificateGetTypeID() ||
        domain > kSecTrustSettingsDomainSystem) return errSecParam;
    if (domain != kSecTrustSettingsDomainSystem) return errSecItemNotFound;
    OSStatus status = loadSystemSettings();
    if (status) return status;
    CFDataRef der = SecCertificateCopyData(certificate);
    if (!der) return errSecDecode;
    NSArray *settings = [systemSettings objectForKey:(id)der];
    CFRelease(der);
    if (!settings) return errSecItemNotFound;
    *result = (CFArrayRef)[settings copy];
    return *result ? errSecSuccess : errSecAllocate;
}
