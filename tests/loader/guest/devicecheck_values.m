/* SPDX-License-Identifier: MIT -- DeviceCheck end-to-end probe.

The probe plays the app-server role: it parses the MDCA attestation record,
imports the embedded P-256 public key through the Security framework and
verifies both the attestation and a fresh assertion signature with
SecKeyVerifySignature. A tampered signature must fail. Token stability is
asserted in-process; the driving checker compares printed tokens across
processes and against a fresh state directory. */
#import <Foundation/Foundation.h>
#import <DeviceCheck/DeviceCheck.h>
#import <Security/SecKey.h>
#include <CommonCrypto/CommonDigest.h>
#include <dispatch/dispatch.h>
#include <stdio.h>
#include <string.h>

typedef void (^TokenCompletion)(NSData *, NSError *);
typedef void (^TokenInvoke)(TokenCompletion);
typedef void (^KeyCompletion)(NSString *, NSError *);
typedef void (^KeyInvoke)(KeyCompletion);
typedef void (^RecordCompletion)(NSData *, NSError *);
typedef void (^RecordInvoke)(RecordCompletion);

static NSData *waitFor(TokenInvoke call) {
    __block NSData *result = nil;
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    call(^(NSData *token, NSError *error) {
        (void)error;
        result = [token retain];
        dispatch_semaphore_signal(done);
    });
    dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
    dispatch_release(done);
    return [result autorelease];
}

static NSString *waitForKey(KeyInvoke call) {
    __block NSString *result = nil;
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    call(^(NSString *keyId, NSError *error) {
        (void)error;
        result = [keyId retain];
        dispatch_semaphore_signal(done);
    });
    dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
    dispatch_release(done);
    return [result autorelease];
}

static NSData *waitForRecord(RecordInvoke call) {
    __block NSData *result = nil;
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    call(^(NSData *record, NSError *error) {
        (void)error;
        result = [record retain];
        dispatch_semaphore_signal(done);
    });
    dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
    dispatch_release(done);
    return [result autorelease];
}

static NSData *sha256(NSString *text) {
    NSData *raw = [text dataUsingEncoding:NSUTF8StringEncoding];
    uint8_t digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(raw.bytes, (CC_LONG)raw.length, digest);
    return [[NSData alloc] initWithBytes:digest length:sizeof(digest)];
}

// MDCA v1: "MDCA" | u8 version | u8 domainLen domain | u8 keyIdLen keyId |
// u16le publicLen public | u8 challengeLen challenge | u8 stampLen stamp |
// u16le signatureLen signature.
typedef struct {
    NSString *domain, *keyId, *stamp;
    NSData *publicPoint, *challenge, *signature;
} MDCARecord;

static BOOL parseMDCA(NSData *data, MDCARecord *out) {
    const uint8_t *b = data.bytes;
    NSUInteger n = data.length, p = 5;
    if (n < 6 || memcmp(b, "MDCA", 4) != 0 || b[4] != 1) return NO;
    NSUInteger length = 0;
    // Each length prefix is immediately followed by its bytes: read one,
    // consume it, then read the next.
    #define MDCA_FIELD(dst, width) do { \
        if (p + (width) > n) return NO; \
        length = (width) == 2 ? ((NSUInteger)b[p] | ((NSUInteger)b[p + 1] << 8)) : b[p]; \
        p += (width); \
        if (p + length > n) return NO; \
        (dst) = b + p; \
        p += length; \
    } while (0)
    const uint8_t *domain = NULL, *keyId = NULL, *publicBytes = NULL,
                  *challengeBytes = NULL, *stamp = NULL, *signatureBytes = NULL;
    NSUInteger domainLength = 0, keyIdLength = 0, publicLength = 0,
               challengeLength = 0, stampLength = 0, signatureLength = 0;
    MDCA_FIELD(domain, 1);
    domainLength = length;
    MDCA_FIELD(keyId, 1);
    keyIdLength = length;
    MDCA_FIELD(publicBytes, 2);
    publicLength = length;
    MDCA_FIELD(challengeBytes, 1);
    challengeLength = length;
    MDCA_FIELD(stamp, 1);
    stampLength = length;
    MDCA_FIELD(signatureBytes, 2);
    signatureLength = length;
    out->domain = [[NSString alloc] initWithBytes:domain length:domainLength encoding:NSUTF8StringEncoding];
    out->keyId = [[NSString alloc] initWithBytes:keyId length:keyIdLength encoding:NSUTF8StringEncoding];
    out->publicPoint = [[NSData alloc] initWithBytes:publicBytes length:publicLength];
    out->challenge = [[NSData alloc] initWithBytes:challengeBytes length:challengeLength];
    out->stamp = [[NSString alloc] initWithBytes:stamp length:stampLength encoding:NSUTF8StringEncoding];
    out->signature = [[NSData alloc] initWithBytes:signatureBytes length:signatureLength];
    return YES;
}

static NSData *canonical(NSString *domain, NSString *keyId, NSData *publicPoint,
                          NSData *challenge, NSString *stamp) {
    NSMutableData *data = [[NSMutableData alloc] init];
    [data appendData:[[NSString stringWithFormat:@"mine-devicecheck-%@-v1", domain]
                      dataUsingEncoding:NSUTF8StringEncoding]];
    [data appendBytes:"\x01" length:1];
    [data appendData:[keyId dataUsingEncoding:NSUTF8StringEncoding]];
    [data appendBytes:"\x02" length:1];
    if (publicPoint)
        [data appendData:publicPoint];
    [data appendBytes:"\x03" length:1];
    [data appendData:challenge];
    [data appendBytes:"\x04" length:1];
    [data appendData:[stamp dataUsingEncoding:NSUTF8StringEncoding]];
    return data;
}

static void releaseMDCA(MDCARecord *record) {
    [record->domain release];
    [record->keyId release];
    [record->publicPoint release];
    [record->challenge release];
    [record->stamp release];
    [record->signature release];
}

int main(void) {
    @autoreleasepool {
        DCDevice *device = DCDevice.currentDevice;
        if (!device.isSupported) {
            fprintf(stderr, "FAIL device unsupported\n");
            return 1;
        }
        NSData *first = waitFor(^(TokenCompletion done) {
            [device generateTokenWithCompletionHandler:done];
        });
        if (first.length != 32) {
            fprintf(stderr, "FAIL token length %lu\n", (unsigned long)first.length);
            return 2;
        }
        NSData *second = waitFor(^(TokenCompletion done) {
            [device generateTokenWithCompletionHandler:done];
        });
        if (![first isEqual:second]) {
            fprintf(stderr, "FAIL token changed between calls\n");
            return 3;
        }
        const uint8_t *tokenBytes = first.bytes;
        printf("TOKEN=");
        for (NSUInteger i = 0; i < first.length; ++i)
            printf("%02x", tokenBytes[i]);
        printf("\n");
        fflush(stdout);

        DCAppAttestService *attest = DCAppAttestService.sharedService;
        if (!attest.isSupported) {
            fprintf(stderr, "FAIL app attest unsupported\n");
            return 4;
        }
        NSString *keyId = waitForKey(^(KeyCompletion done) {
            [attest generateKeyWithCompletionHandler:done];
        });
        if (keyId.length != 64) {
            fprintf(stderr, "FAIL key identifier %lu\n", (unsigned long)keyId.length);
            return 5;
        }

        NSData *attestHash = sha256(@"attest-challenge");
        NSData *attestation = waitForRecord(^(RecordCompletion done) {
            [attest attestKey:keyId clientDataHash:attestHash completionHandler:done];
        });
        MDCARecord attested;
        if (!parseMDCA(attestation, &attested)) {
            fprintf(stderr, "FAIL attestation record layout\n");
            return 6;
        }
        if (![attested.keyId isEqualToString:keyId] ||
            attested.publicPoint.length != 65 || ((const uint8_t *)attested.publicPoint.bytes)[0] != 4 ||
            ![attested.challenge isEqualToData:attestHash] ||
            ![attested.domain isEqualToString:@"attestation"]) {
            fprintf(stderr, "FAIL attestation fields\n");
            releaseMDCA(&attested);
            return 7;
        }
        uint8_t digest[CC_SHA256_DIGEST_LENGTH];
        CC_SHA256(attested.publicPoint.bytes, (CC_LONG)attested.publicPoint.length, digest);
        char expected[65];
        for (int i = 0; i < 32; ++i)
            snprintf(expected + 2 * i, sizeof(expected) - 2 * i, "%02x", digest[i]);
        if (![keyId isEqualToString:[[NSString alloc] initWithUTF8String:expected]]) {
            fprintf(stderr, "FAIL key identifier is not the public key digest\n");
            releaseMDCA(&attested);
            return 8;
        }

        SecKeyRef publicKey = SecKeyCreateWithData((CFDataRef)attested.publicPoint, (CFDictionaryRef)@{
            (id)kSecAttrKeyType: (id)kSecAttrKeyTypeECSECPrimeRandom,
            (id)kSecAttrKeyClass: (id)kSecAttrKeyClassPublic}, NULL);
        if (!publicKey) {
            fprintf(stderr, "FAIL public key import\n");
            releaseMDCA(&attested);
            return 9;
        }
        NSData *attestPayload = canonical(attested.domain, attested.keyId, attested.publicPoint,
                                          attested.challenge, attested.stamp);
        if (!SecKeyVerifySignature(publicKey, kSecKeyAlgorithmECDSASignatureMessageX962SHA256,
                                   (CFDataRef)attestPayload, (CFDataRef)attested.signature, NULL)) {
            fprintf(stderr, "FAIL attestation signature verification\n");
            [(id)attestPayload release];
            releaseMDCA(&attested);
            return 10;
        }
        [(id)attestPayload release];
        NSMutableData *tampered = [[attested.signature mutableCopy] autorelease];
        ((uint8_t *)tampered.mutableBytes)[tampered.length / 2] ^= 0x40;
        NSData *tamperPayload = canonical(attested.domain, attested.keyId, attested.publicPoint,
                                          attested.challenge, attested.stamp);
        if (SecKeyVerifySignature(publicKey, kSecKeyAlgorithmECDSASignatureMessageX962SHA256,
                                  (CFDataRef)tamperPayload, (CFDataRef)tampered, NULL)) {
            fprintf(stderr, "FAIL tampered signature verified\n");
            [(id)tamperPayload release];
            releaseMDCA(&attested);
            return 11;
        }
        [(id)tamperPayload release];
        releaseMDCA(&attested);

        NSData *assertHash = sha256(@"assert-challenge");
        NSData *assertion = waitForRecord(^(RecordCompletion done) {
            [attest generateAssertion:keyId clientDataHash:assertHash completionHandler:done];
        });
        MDCARecord asserted;
        if (!parseMDCA(assertion, &asserted) ||
            ![asserted.domain isEqualToString:@"assertion"] ||
            ![asserted.keyId isEqualToString:keyId] ||
            ![asserted.challenge isEqualToData:assertHash]) {
            fprintf(stderr, "FAIL assertion fields\n");
            releaseMDCA(&asserted);
            return 12;
        }
        NSData *assertPayload = canonical(asserted.domain, asserted.keyId, asserted.publicPoint,
                                          asserted.challenge, asserted.stamp);
        BOOL verified = SecKeyVerifySignature(publicKey, kSecKeyAlgorithmECDSASignatureMessageX962SHA256,
                                              (CFDataRef)assertPayload, (CFDataRef)asserted.signature, NULL);
        [(id)assertPayload release];
        releaseMDCA(&asserted);
        [(id)publicKey release];
        if (!verified) {
            fprintf(stderr, "FAIL assertion signature verification\n");
            return 13;
        }

        // Error contracts: short hashes and unknown keys report their codes.
        __block NSError *inputError = nil;
        dispatch_semaphore_t done = dispatch_semaphore_create(0);
        [attest attestKey:keyId clientDataHash:[NSData dataWithBytes:"short" length:5]
            completionHandler:^(NSData *record, NSError *error) {
                (void)record;
                inputError = [error retain];
                dispatch_semaphore_signal(done);
            }];
        dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
        dispatch_release(done);
        if (inputError.code != DCErrorInvalidInput) {
            fprintf(stderr, "FAIL short hash error %ld\n", (long)inputError.code);
            [inputError release];
            return 14;
        }
        [inputError release];
        __block NSError *keyError = nil;
        done = dispatch_semaphore_create(0);
        [attest generateAssertion:@"0000000000000000000000000000000000000000000000000000000000000000"
            clientDataHash:assertHash completionHandler:^(NSData *record, NSError *error) {
                (void)record;
                keyError = [error retain];
                dispatch_semaphore_signal(done);
            }];
        dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
        dispatch_release(done);
        if (keyError.code != DCErrorInvalidKey) {
            fprintf(stderr, "FAIL unknown key error %ld\n", (long)keyError.code);
            [keyError release];
            return 15;
        }
        [keyError release];

        printf("DEVICECHECK_OK\n");
        return 0;
    }
}
