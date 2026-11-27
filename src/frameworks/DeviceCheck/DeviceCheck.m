/* SPDX-License-Identifier: MIT -- DeviceCheck backed by a persistent SQLite
 * store and the Security framework's Mbed TLS key operations. A Mine backend
 * can use the persistent installation token and verify the local P-256 signed
 * records. The Mine token and MDCA record format are incompatible with Apple's
 * DeviceCheck and App Attest server protocols. */
#import <DeviceCheck/DeviceCheck.h>
#include <dispatch/dispatch.h>
#include <Foundation/Foundation.h>
#include <Security/SecKey.h>
#include <Security/SecRandom.h>
#include <CommonCrypto/CommonDigest.h>
#include <sqlite3.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

NSErrorDomain const DCErrorDomain = @"com.apple.devicecheck.error";

static NSString *deviceCheckDatabasePath(void) {
    const char *state = getenv("XDG_STATE_HOME");
    NSString *dir = nil;
    if (state && *state) {
        dir = [[NSString stringWithUTF8String:state] stringByAppendingPathComponent:@"mine"];
    } else {
        dir = [NSHomeDirectory() stringByAppendingPathComponent:@".local/state/mine"];
    }
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
    return [dir stringByAppendingPathComponent:@"devicecheck.sqlite"];
}

// Every operation opens its own short-lived connection: callers arrive from
// arbitrary dispatch queues and SQLite connections are not safe to share.
static sqlite3 *openStore(NSError **error) {
    NSString *path = deviceCheckDatabasePath();
    sqlite3 *db = NULL;
    if (sqlite3_open(path.UTF8String, &db) != SQLITE_OK) {
        if (error)
            *error = [[NSError alloc] initWithDomain:DCErrorDomain code:DCErrorUnknownSystemFailure
                                          userInfo:@{NSLocalizedDescriptionKey: @"The device record store could not be opened."}];
        if (db) sqlite3_close(db);
        return NULL;
    }
    sqlite3_busy_timeout(db, 2000);
    if (sqlite3_exec(db, "CREATE TABLE IF NOT EXISTS device (id INTEGER PRIMARY KEY CHECK(id=1), token BLOB NOT NULL);"
                     "CREATE TABLE IF NOT EXISTS attest_keys (key_id TEXT PRIMARY KEY, "
                     "public_point BLOB NOT NULL, private_blob BLOB NOT NULL, created_ts REAL NOT NULL);",
                     NULL, NULL, NULL) != SQLITE_OK) {
        if (error)
            *error = [[NSError alloc] initWithDomain:DCErrorDomain code:DCErrorUnknownSystemFailure
                                          userInfo:@{NSLocalizedDescriptionKey: @"The device record schema could not be created."}];
        sqlite3_close(db);
        return NULL;
    }
    return db;
}

static NSData *storedDeviceToken(sqlite3 *db) {
    sqlite3_stmt *statement = NULL;
    NSData *token = nil;
    if (sqlite3_prepare_v2(db, "SELECT token FROM device WHERE id=1", -1, &statement, NULL) == SQLITE_OK) {
        if (sqlite3_step(statement) == SQLITE_ROW) {
            const void *bytes = sqlite3_column_blob(statement, 0);
            int length = sqlite3_column_bytes(statement, 0);
            if (bytes && length == 32)
                token = [[NSData alloc] initWithBytes:bytes length:length];
        }
        sqlite3_finalize(statement);
    }
    return token;
}

// Load the durable token, minting and persisting it on first use.
static NSData *loadOrCreateDeviceToken(NSError **error) {
    sqlite3 *db = openStore(error);
    if (!db) return nil;
    NSData *token = storedDeviceToken(db);
    if (!token) {
        uint8_t fresh[32];
        if (SecRandomCopyBytes(kSecRandomDefault, sizeof(fresh), fresh) != 0) {
            if (error)
                *error = [[NSError alloc] initWithDomain:DCErrorDomain code:DCErrorUnknownSystemFailure
                                              userInfo:@{NSLocalizedDescriptionKey: @"The device token could not be randomized."}];
        } else {
            sqlite3_stmt *insert = NULL;
            if (sqlite3_prepare_v2(db, "INSERT OR IGNORE INTO device (id, token) VALUES (1, ?1)",
                                   -1, &insert, NULL) == SQLITE_OK) {
                BOOL inserted = sqlite3_bind_blob(insert, 1, fresh, sizeof(fresh), SQLITE_TRANSIENT) == SQLITE_OK &&
                                sqlite3_step(insert) == SQLITE_DONE;
                sqlite3_finalize(insert);
                // Another caller can win the first insertion. Return the durable row in either case.
                if (inserted)
                    token = storedDeviceToken(db);
            }
            if (!token && error)
                *error = [[NSError alloc] initWithDomain:DCErrorDomain code:DCErrorUnknownSystemFailure
                                              userInfo:@{NSLocalizedDescriptionKey: @"The device token could not be stored."}];
        }
    }
    sqlite3_close(db);
    return token;
}

static NSString *hexString(const uint8_t *bytes, size_t length) {
    char text[2 * length + 1];
    for (size_t i = 0; i < length; ++i)
        snprintf(text + 2 * i, sizeof(text) - 2 * i, "%02x", bytes[i]);
    return [[NSString alloc] initWithUTF8String:text];
}

static NSData *canonicalBytes(NSString *domain, NSString *keyId, NSData *publicPoint,
                               NSData *challenge, long long timestamp) {
    char stamp[32];
    int stamped = snprintf(stamp, sizeof(stamp), "%lld", timestamp);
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
    [data appendBytes:stamp length:(NSUInteger)stamped];
    return data;
}

static NSDictionary *recordForKey(sqlite3 *db, NSString *keyId) {
    sqlite3_stmt *statement = NULL;
    NSDictionary *record = nil;
    if (sqlite3_prepare_v2(db, "SELECT public_point, private_blob, created_ts FROM attest_keys WHERE key_id=?1",
                            -1, &statement, NULL) == SQLITE_OK) {
        sqlite3_bind_text(statement, 1, keyId.UTF8String, -1, SQLITE_TRANSIENT);
        if (sqlite3_step(statement) == SQLITE_ROW) {
            const void *publicBytes = sqlite3_column_blob(statement, 0);
            const void *privateBytes = sqlite3_column_blob(statement, 1);
            int publicLength = sqlite3_column_bytes(statement, 0);
            int privateLength = sqlite3_column_bytes(statement, 1);
            record = @{@"public": [[NSData alloc] initWithBytes:publicBytes length:publicLength],
                       @"private": [[NSData alloc] initWithBytes:privateBytes length:privateLength]};
        }
        sqlite3_finalize(statement);
    }
    return record;
}

static void complete(void (^block)(id, NSError *), id value, NSError *error) {
    if (!block) return;
    void (^copied)(id, NSError *) = [block copy];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        @autoreleasepool {
            copied(value, error);
        }
        [copied release];
    });
}

static NSString *persistAttestKey(NSError **error) {
    NSDictionary *attributes = @{(id)kSecAttrKeyType: (id)kSecAttrKeyTypeECSECPrimeRandom,
                                 (id)kSecAttrKeySizeInBits: @256};
    SecKeyRef key = SecKeyCreateRandomKey((CFDictionaryRef)attributes, (CFErrorRef *)error);
    if (!key) return nil;
    NSData *privateBlob = (NSData *)SecKeyCopyExternalRepresentation(key, NULL);
    [(id)key release];
    if (!privateBlob || privateBlob.length != 1 + 2 * 32 + 32) {
        if (*error == nil)
            *error = [[NSError alloc] initWithDomain:DCErrorDomain code:DCErrorUnknownSystemFailure
                                          userInfo:@{NSLocalizedDescriptionKey: @"The attestation key could not be exported."}];
        return nil;
    }
    // X9.63 private form is 0x04||X||Y||d: the leading 65 bytes are the public point.
    NSData *publicPoint = [privateBlob subdataWithRange:NSMakeRange(0, 1 + 2 * 32)];
    uint8_t digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(publicPoint.bytes, (CC_LONG)publicPoint.length, digest);
    NSString *keyId = hexString(digest, sizeof(digest));
    sqlite3 *db = openStore(error);
    if (!db) return nil;
    sqlite3_stmt *insert = NULL;
    NSString *saved = nil;
    if (sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO attest_keys (key_id, public_point, private_blob, created_ts) "
                           "VALUES (?1, ?2, ?3, ?4)", -1, &insert, NULL) == SQLITE_OK) {
        sqlite3_bind_text(insert, 1, keyId.UTF8String, -1, SQLITE_TRANSIENT);
        sqlite3_bind_blob(insert, 2, publicPoint.bytes, (int)publicPoint.length, SQLITE_TRANSIENT);
        sqlite3_bind_blob(insert, 3, privateBlob.bytes, (int)privateBlob.length, SQLITE_TRANSIENT);
        sqlite3_bind_double(insert, 4, [NSDate timeIntervalSinceReferenceDate]);
        if (sqlite3_step(insert) == SQLITE_DONE)
            saved = keyId;
        sqlite3_finalize(insert);
    }
    sqlite3_close(db);
    [privateBlob release];
    if (!saved && *error == nil)
        *error = [[NSError alloc] initWithDomain:DCErrorDomain code:DCErrorUnknownSystemFailure
                                      userInfo:@{NSLocalizedDescriptionKey: @"The attestation key could not be stored."}];
    return saved;
}

static NSData *signedRecord(NSString *domain, NSString *keyId, NSData *challenge, NSError **error) {
    if (challenge.length != 32) {
        *error = [[NSError alloc] initWithDomain:DCErrorDomain code:DCErrorInvalidInput
                                      userInfo:@{NSLocalizedDescriptionKey: @"The client data hash must be 32 bytes."}];
        return nil;
    }
    sqlite3 *db = openStore(error);
    if (!db) return nil;
    NSDictionary *record = recordForKey(db, keyId);
    sqlite3_close(db);
    if (!record) {
        *error = [[NSError alloc] initWithDomain:DCErrorDomain code:DCErrorInvalidKey
                                      userInfo:@{NSLocalizedDescriptionKey: @"The attestation key identifier is unknown."}];
        return nil;
    }
    NSDictionary *attributes = @{(id)kSecAttrKeyType: (id)kSecAttrKeyTypeECSECPrimeRandom,
                                 (id)kSecAttrKeyClass: (id)kSecAttrKeyClassPrivate};
    SecKeyRef key = SecKeyCreateWithData((CFDataRef)record[@"private"], (CFDictionaryRef)attributes, (CFErrorRef *)error);
    if (!key) return nil;
    long long timestamp = (long long)([[NSDate date] timeIntervalSince1970] * 1000.0);
    NSData *publicPoint = [record[@"public"] copy];
    NSData *payload = canonicalBytes(domain, keyId, publicPoint, challenge, timestamp);
    CFDataRef signature = SecKeyCreateSignature(key, kSecKeyAlgorithmECDSASignatureMessageX962SHA256,
                                                 (CFDataRef)payload, (CFErrorRef *)error);
    [(id)key release];
    [payload release];
    if (!signature) return nil;
    // Deterministic self-describing record: the plist serializer is off the
    // worker-thread path by design (see NSPropertyListSerialization note in
    // the checker), and a fixed layout lets any backend parse without a
    // property-list implementation at all.
    const char *stamp = [[NSString stringWithFormat:@"%lld", timestamp]
                          UTF8String];
    NSData *keyIdBytes = [keyId dataUsingEncoding:NSUTF8StringEncoding];
    NSMutableData *blob = [[NSMutableData alloc] init];
    [blob appendBytes:"MDCA" length:4];
    uint8_t version = 1, domainLength = (uint8_t)[domain length];
    [blob appendBytes:&version length:1];
    [blob appendBytes:&domainLength length:1];
    [blob appendData:[domain dataUsingEncoding:NSUTF8StringEncoding]];
    uint8_t keyIdLength = (uint8_t)keyIdBytes.length;
    [blob appendBytes:&keyIdLength length:1];
    [blob appendData:keyIdBytes];
    uint16_t publicLength = (uint16_t)publicPoint.length;
    uint16_t low = publicLength & 0xff, high = publicLength >> 8;
    [blob appendBytes:&low length:1];
    [blob appendBytes:&high length:1];
    [blob appendData:publicPoint];
    uint8_t challengeLength = (uint8_t)challenge.length;
    [blob appendBytes:&challengeLength length:1];
    [blob appendData:challenge];
    uint8_t stampLength = (uint8_t)strlen(stamp);
    [blob appendBytes:&stampLength length:1];
    [blob appendBytes:stamp length:stampLength];
    uint16_t signatureLength = (uint16_t)[(NSData *)signature length];
    low = signatureLength & 0xff; high = signatureLength >> 8;
    [blob appendBytes:&low length:1];
    [blob appendBytes:&high length:1];
    [blob appendData:(NSData *)signature];
    [(id)publicPoint release];
    [(id)signature release];
    return blob;
}

@implementation DCDevice

+ (DCDevice *)currentDevice {
    static DCDevice *shared = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [[DCDevice alloc] init]; });
    return shared;
}

- (BOOL)isSupported {
    return YES;
}

- (void)generateTokenWithCompletionHandler:(void (^)(NSData *token, NSError *error))completion {
    if (!completion) return;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        @autoreleasepool {
            NSError *error = nil;
            NSData *token = loadOrCreateDeviceToken(&error);
            completion(token, token ? nil : error);
            [token release];
            [error release];
        }
    });
}

@end

@implementation DCAppAttestService

+ (DCAppAttestService *)sharedService {
    static DCAppAttestService *shared = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [[DCAppAttestService alloc] init]; });
    return shared;
}

- (BOOL)isSupported {
    return YES;
}

- (void)generateKeyWithCompletionHandler:(void (^)(NSString *keyId, NSError *error))completionHandler {
    if (!completionHandler) return;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        @autoreleasepool {
            NSError *error = nil;
            NSString *keyId = persistAttestKey(&error);
            completionHandler(keyId, keyId ? nil : error);
            [keyId release];
            [error release];
        }
    });
}

- (void)attestKey:(NSString *)keyId
   clientDataHash:(NSData *)clientDataHash
completionHandler:(void (^)(NSData *attestationObject, NSError *error))completionHandler {
    if (!completionHandler) return;
    if (!keyId || !clientDataHash) {
        complete(completionHandler, nil, [[NSError alloc] initWithDomain:DCErrorDomain code:DCErrorInvalidInput
                                                              userInfo:@{NSLocalizedDescriptionKey: @"A key identifier and a 32-byte hash are required."}]);
        return;
    }
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        @autoreleasepool {
            NSError *error = nil;
            NSData *attestation = signedRecord(@"attestation", keyId, clientDataHash, &error);
            completionHandler(attestation, attestation ? nil : error);
            [attestation release];
            [error release];
        }
    });
}

- (void)generateAssertion:(NSString *)keyId
           clientDataHash:(NSData *)clientDataHash
        completionHandler:(void (^)(NSData *assertionObject, NSError *error))completionHandler {
    if (!completionHandler) return;
    if (!keyId || !clientDataHash) {
        complete(completionHandler, nil, [[NSError alloc] initWithDomain:DCErrorDomain code:DCErrorInvalidInput
                                                              userInfo:@{NSLocalizedDescriptionKey: @"A key identifier and a 32-byte hash are required."}]);
        return;
    }
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        @autoreleasepool {
            NSError *error = nil;
            NSData *assertion = signedRecord(@"assertion", keyId, clientDataHash, &error);
            completionHandler(assertion, assertion ? nil : error);
            [assertion release];
            [error release];
        }
    });
}

@end
