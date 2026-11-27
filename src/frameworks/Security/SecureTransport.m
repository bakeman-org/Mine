/* SPDX-License-Identifier: MIT -- independently authored callback-driven TLS.
 * Mbed TLS handles records/cryptography. Mine's shared SecTrust verifier remains
 * authoritative; an explicit break-on-auth delegates that decision to the caller.
 */
#include "MineSecureTransport.h"
#import <Foundation/Foundation.h>
#include <Security/SecPolicy.h>
#include <Security/SecureTransport.h>
#define MBEDTLS_ALLOW_PRIVATE_ACCESS
#include <limits.h>
#include <mbedtls/dhm.h>
#include <mbedtls/error.h>
#include <mbedtls/ssl.h>
#include <mbedtls/ssl_ciphersuites.h>
#include <ssl_misc.h>
#include <stdlib.h>
#include <string.h>

@interface MineSSLContext : NSObject {
  @public
    mbedtls_ssl_context tls;
    mbedtls_ssl_config config;
    mbedtls_x509_crt ownCertificates;
    mbedtls_pk_context ownKey;
    mbedtls_dhm_context dh;
    SSLConnectionRef connection;
    SSLReadFunc readCallback;
    SSLWriteFunc writeCallback;
    SSLProtocolSide side;
    SSLSessionState sessionState;
    SSLProtocol minimum, maximum;
    SSLAuthenticate authenticate;
    NSRecursiveLock *lock;
    NSData *hostname;
    NSArray *alpn;
    char **alpnNames;
    int *ciphers;
    BOOL options[10], configured, peerNotified, certificateRequested;
    SecTrustRef peerTrust;
    OSStatus callbackError;
}
@end
@implementation MineSSLContext
- (instancetype)init {
    if ((self = [super init])) {
        mbedtls_ssl_init(&tls);
        mbedtls_ssl_config_init(&config);
        mbedtls_x509_crt_init(&ownCertificates);
        mbedtls_pk_init(&ownKey);
        mbedtls_dhm_init(&dh);
        minimum = kTLSProtocol1;
        maximum = kTLSProtocol12;
        lock = [NSRecursiveLock new];
        if (!lock) {
            [self release];
            return nil;
        }
    }
    return self;
}
- (void)dealloc {
    mbedtls_ssl_free(&tls);
    mbedtls_ssl_config_free(&config);
    mbedtls_x509_crt_free(&ownCertificates);
    mbedtls_pk_free(&ownKey);
    mbedtls_dhm_free(&dh);
    if (peerTrust)
        CFRelease(peerTrust);
    if (alpnNames) {
        for (size_t i = 0; alpnNames[i]; i++)
            free(alpnNames[i]);
        free(alpnNames);
    }
    free(ciphers);
    [hostname release];
    [alpn release];
    [lock release];
    [super dealloc];
}
@end
static MineSSLContext *sslObject(SSLContextRef reference) {
    id object = (id)reference;
    return [object isKindOfClass:MineSSLContext.class] ? object : nil;
}
static int tlsRandom(void *context, unsigned char *bytes, size_t count) {
    (void)context;
    arc4random_buf(bytes, count);
    return 0;
}
static int tlsReceive(void *context, unsigned char *bytes, size_t count) {
    MineSSLContext *value = context;
    size_t actual = count;
    OSStatus status = value->readCallback(value->connection, bytes, &actual);
    if (actual > count || actual > INT_MAX) {
        value->callbackError = errSSLInternal;
        return MBEDTLS_ERR_SSL_INTERNAL_ERROR;
    }
    if (actual && (status == 0 || status == errSSLWouldBlock))
        return (int)actual;
    if (status == errSSLWouldBlock)
        return MBEDTLS_ERR_SSL_WANT_READ;
    if (status == errSSLClosedGraceful || (!status && !actual))
        return 0;
    value->callbackError = status ? status : errSSLClosedAbort;
    return MBEDTLS_ERR_SSL_INTERNAL_ERROR;
}
static int tlsSend(void *context, const unsigned char *bytes, size_t count) {
    MineSSLContext *value = context;
    size_t actual = count;
    OSStatus status = value->writeCallback(value->connection, bytes, &actual);
    if (actual > count || actual > INT_MAX) {
        value->callbackError = errSSLInternal;
        return MBEDTLS_ERR_SSL_INTERNAL_ERROR;
    }
    if (actual && (status == 0 || status == errSSLWouldBlock))
        return (int)actual;
    if (status == errSSLWouldBlock || (!status && !actual))
        return MBEDTLS_ERR_SSL_WANT_WRITE;
    value->callbackError = status;
    return MBEDTLS_ERR_SSL_INTERNAL_ERROR;
}
static OSStatus tlsStatus(MineSSLContext *value, int code) {
    if (!code)
        return errSecSuccess;
    if (code == MBEDTLS_ERR_SSL_WANT_READ || code == MBEDTLS_ERR_SSL_WANT_WRITE)
        return errSSLWouldBlock;
    if (code == MBEDTLS_ERR_SSL_PEER_CLOSE_NOTIFY) {
        value->sessionState = kSSLClosed;
        return errSSLClosedGraceful;
    }
    if (value->callbackError) {
        OSStatus status = value->callbackError;
        value->callbackError = 0;
        value->sessionState = kSSLAborted;
        return status;
    }
    value->sessionState = kSSLAborted;
    if (code == MBEDTLS_ERR_SSL_CONN_EOF)
        return errSSLClosedNoNotify;
    if (code == MBEDTLS_ERR_X509_CERT_VERIFY_FAILED)
        return errSSLXCertChainInvalid;
    if (code == MBEDTLS_ERR_SSL_HANDSHAKE_FAILURE)
        return errSSLNegotiation;
    if (code == MBEDTLS_ERR_SSL_ALLOC_FAILED)
        return errSecAllocate;
    if (code == MBEDTLS_ERR_SSL_BAD_INPUT_DATA)
        return errSecParam;
    return errSSLProtocol;
}
static const mbedtls_x509_crt *peerCertificate(MineSSLContext *value) {
    const mbedtls_x509_crt *peer = mbedtls_ssl_get_peer_cert(&value->tls);
    if (!peer && value->tls.MBEDTLS_PRIVATE(session_negotiate))
        peer = value->tls.MBEDTLS_PRIVATE(session_negotiate)->MBEDTLS_PRIVATE(peer_cert);
    return peer;
}
static OSStatus makePeerTrust(MineSSLContext *value) {
    if (value->peerTrust)
        return 0;
    const mbedtls_x509_crt *peer = peerCertificate(value);
    if (!peer || !peer->raw.len)
        return errSSLBadCert;
    NSMutableArray *certificates = [NSMutableArray array];
    for (; peer && peer->raw.len; peer = peer->next) {
        CFDataRef der = CFDataCreate(NULL, peer->raw.p, peer->raw.len);
        SecCertificateRef certificate = der ? SecCertificateCreateWithData(NULL, der) : NULL;
        if (der)
            CFRelease(der);
        if (!certificate)
            return errSSLBadCert;
        [certificates addObject:(id)certificate];
        CFRelease(certificate);
    }
    NSString *name = value->hostname
                         ? [[[NSString alloc] initWithData:value->hostname
                                                  encoding:NSUTF8StringEncoding] autorelease]
                         : nil;
    SecPolicyRef policy = SecPolicyCreateSSL(value->side == kSSLClientSide, (CFStringRef)name);
    if (!policy)
        return errSecAllocate;
    OSStatus status =
        SecTrustCreateWithCertificates((CFArrayRef)certificates, policy, &value->peerTrust);
    CFRelease(policy);
    return status;
}
static OSStatus defaultPeerVerification(MineSSLContext *value) {
    if (value->side == kSSLServerSide && value->authenticate == kNeverAuthenticate)
        return 0;
    if (value->side == kSSLServerSide && value->authenticate == kTryAuthenticate &&
        !peerCertificate(value))
        return 0;
    OSStatus status = makePeerTrust(value);
    if (status)
        return status;
    SecTrustResultType result = kSecTrustResultInvalid;
    status = SecTrustEvaluate(value->peerTrust, &result);
    if (status)
        return status;
    return result == kSecTrustResultProceed || result == kSecTrustResultUnspecified
               ? 0
               : errSSLXCertChainInvalid;
}
static OSStatus configure(MineSSLContext *value) {
    if (value->configured)
        return 0;
    if (!value->readCallback || !value->writeCallback)
        return errSecParam;
    if (value->maximum != kTLSProtocol12)
        return errSSLNegotiation;
    int status = mbedtls_ssl_config_defaults(
        &value->config,
        value->side == kSSLClientSide ? MBEDTLS_SSL_IS_CLIENT : MBEDTLS_SSL_IS_SERVER,
        MBEDTLS_SSL_TRANSPORT_STREAM, MBEDTLS_SSL_PRESET_DEFAULT);
    if (status)
        return tlsStatus(value, status);
    mbedtls_ssl_conf_rng(&value->config, tlsRandom, NULL);
    // Do not release plaintext to a client until SecTrust succeeds or the
    // caller explicitly accepts the documented break-on-auth continuation.
    int auth = value->side == kSSLServerSide && value->authenticate == kNeverAuthenticate
                   ? MBEDTLS_SSL_VERIFY_NONE
                   : MBEDTLS_SSL_VERIFY_OPTIONAL;
    mbedtls_ssl_conf_authmode(&value->config, auth);
    mbedtls_ssl_conf_min_tls_version(&value->config, MBEDTLS_SSL_VERSION_TLS1_2);
    mbedtls_ssl_conf_max_tls_version(&value->config, MBEDTLS_SSL_VERSION_TLS1_2);
    if (value->ciphers)
        mbedtls_ssl_conf_ciphersuites(&value->config, value->ciphers);
    if (value->alpnNames &&
        (status = mbedtls_ssl_conf_alpn_protocols(&value->config, (const char **)value->alpnNames)))
        return tlsStatus(value, status);
    if (value->ownCertificates.raw.len &&
        (status =
             mbedtls_ssl_conf_own_cert(&value->config, &value->ownCertificates, &value->ownKey)))
        return tlsStatus(value, status);
    if (mbedtls_mpi_size(&value->dh.MBEDTLS_PRIVATE(P)) &&
        (status = mbedtls_ssl_conf_dh_param_ctx(&value->config, &value->dh)))
        return tlsStatus(value, status);
    if ((status = mbedtls_ssl_setup(&value->tls, &value->config)))
        return tlsStatus(value, status);
    if (value->hostname) {
        NSMutableData *terminated = [value->hostname mutableCopy];
        char zero = 0;
        [terminated appendBytes:&zero length:1];
        status = mbedtls_ssl_set_hostname(&value->tls, terminated.bytes);
        [terminated release];
        if (status)
            return tlsStatus(value, status);
    }
    mbedtls_ssl_set_bio(&value->tls, value, tlsSend, tlsReceive, NULL);
    value->configured = YES;
    value->sessionState = kSSLHandshake;
    return 0;
}
CFTypeID SSLContextGetTypeID(void) {
    return (CFTypeID)MineSSLContext.class;
}
SSLContextRef SSLCreateContext(CFAllocatorRef allocator, SSLProtocolSide side,
                               SSLConnectionType type) {
    (void)allocator;
    if ((side != kSSLClientSide && side != kSSLServerSide) || type != kSSLStreamType)
        return NULL;
    MineSSLContext *value = [MineSSLContext new];
    value->side = side;
    return (SSLContextRef)value;
}
OSStatus SSLSetIOFuncs(SSLContextRef reference, SSLReadFunc read, SSLWriteFunc write) {
    MineSSLContext *v = sslObject(reference);
    if (!v || !read || !write)
        return errSecParam;
    [v->lock lock];
    OSStatus status = v->configured ? errSecParam : 0;
    if (!status) {
        v->readCallback = read;
        v->writeCallback = write;
    }
    [v->lock unlock];
    return status;
}
OSStatus SSLSetConnection(SSLContextRef reference, SSLConnectionRef connection) {
    MineSSLContext *v = sslObject(reference);
    if (!v)
        return errSecParam;
    [v->lock lock];
    v->connection = connection;
    [v->lock unlock];
    return 0;
}
OSStatus SSLGetConnection(SSLContextRef reference, SSLConnectionRef *connection) {
    MineSSLContext *v = sslObject(reference);
    if (!v || !connection)
        return errSecParam;
    *connection = v->connection;
    return 0;
}
OSStatus SSLSetPeerDomainName(SSLContextRef reference, const char *name, size_t length) {
    MineSSLContext *v = sslObject(reference);
    if (!v || (length && !name) || length > 255 || (length && memchr(name, 0, length)))
        return errSecParam;
    NSData *data = length ? [[NSData alloc] initWithBytes:name length:length] : nil;
    if (length && ![[[NSString alloc] initWithData:data
                                          encoding:NSUTF8StringEncoding] autorelease]) {
        [data release];
        return errSecParam;
    }
    [v->lock lock];
    OSStatus status = v->configured ? errSecParam : 0;
    if (!status) {
        [v->hostname release];
        v->hostname = data;
        data = nil;
    }
    [v->lock unlock];
    [data release];
    return status;
}
OSStatus SSLGetPeerDomainNameLength(SSLContextRef reference, size_t *length) {
    MineSSLContext *v = sslObject(reference);
    if (!v || !length)
        return errSecParam;
    *length = v->hostname.length;
    return 0;
}
OSStatus SSLGetPeerDomainName(SSLContextRef reference, char *name, size_t *length) {
    MineSSLContext *v = sslObject(reference);
    if (!v || !length)
        return errSecParam;
    size_t size = v->hostname.length;
    if (*length < size) {
        *length = size;
        return errSSLBufferOverflow;
    }
    if (size && !name)
        return errSecParam;
    if (size)
        memcpy(name, v->hostname.bytes, size);
    *length = size;
    return 0;
}
OSStatus SSLSetSessionOption(SSLContextRef reference, SSLSessionOption option, Boolean enabled) {
    MineSSLContext *v = sslObject(reference);
    if (!v || (unsigned)option >= 10)
        return errSecParam;
    if (enabled && option >= kSSLSessionOptionFalseStart)
        return errSecUnimplemented;
    [v->lock lock];
    OSStatus status = v->configured ? errSecParam : 0;
    if (!status)
        v->options[option] = enabled != 0;
    [v->lock unlock];
    return status;
}
OSStatus SSLGetSessionOption(SSLContextRef reference, SSLSessionOption option, Boolean *enabled) {
    MineSSLContext *v = sslObject(reference);
    if (!v || !enabled || (unsigned)option >= 10)
        return errSecParam;
    *enabled = v->options[option];
    return 0;
}
static BOOL protocolBound(SSLProtocol protocol) {
    return protocol == kTLSProtocol1 || protocol == kTLSProtocol11 || protocol == kTLSProtocol12;
}
OSStatus SSLSetProtocolVersionMin(SSLContextRef reference, SSLProtocol protocol) {
    MineSSLContext *v = sslObject(reference);
    if (!v || !protocolBound(protocol))
        return errSecParam;
    [v->lock lock];
    OSStatus status = v->configured ? errSecParam : 0;
    if (!status)
        v->minimum = protocol;
    [v->lock unlock];
    return status;
}
OSStatus SSLSetProtocolVersionMax(SSLContextRef reference, SSLProtocol protocol) {
    MineSSLContext *v = sslObject(reference);
    if (!v || !protocolBound(protocol))
        return errSecParam;
    [v->lock lock];
    OSStatus status = v->configured ? errSecParam : 0;
    if (!status)
        v->maximum = protocol;
    [v->lock unlock];
    return status;
}
OSStatus SSLGetProtocolVersionMin(SSLContextRef reference, SSLProtocol *protocol) {
    MineSSLContext *v = sslObject(reference);
    if (!v || !protocol)
        return errSecParam;
    *protocol = v->minimum;
    return 0;
}
OSStatus SSLGetProtocolVersionMax(SSLContextRef reference, SSLProtocol *protocol) {
    MineSSLContext *v = sslObject(reference);
    if (!v || !protocol)
        return errSecParam;
    *protocol = v->maximum;
    return 0;
}
OSStatus SSLGetNegotiatedProtocolVersion(SSLContextRef reference, SSLProtocol *protocol) {
    MineSSLContext *v = sslObject(reference);
    if (!v || !protocol)
        return errSecParam;
    *protocol = kSSLProtocolUnknown;
    if (v->sessionState != kSSLConnected)
        return errSSLNegotiation;
    *protocol = kTLSProtocol12;
    return 0;
}
static size_t cipherCount(const int *list) {
    size_t n = 0;
    while (list && list[n])
        n++;
    return n;
}
OSStatus SSLGetNumberSupportedCiphers(SSLContextRef reference, size_t *count) {
    if (!sslObject(reference) || !count)
        return errSecParam;
    *count = cipherCount(mbedtls_ssl_list_ciphersuites());
    return 0;
}
static OSStatus copyCiphers(const int *list, SSLCipherSuite *output, size_t *count) {
    if (!count)
        return errSecParam;
    size_t n = cipherCount(list);
    if (*count < n) {
        *count = n;
        return errSSLBufferOverflow;
    }
    if (n && !output)
        return errSecParam;
    for (size_t i = 0; i < n; i++)
        output[i] = (SSLCipherSuite)list[i];
    *count = n;
    return 0;
}
OSStatus SSLGetSupportedCiphers(SSLContextRef reference, SSLCipherSuite *output, size_t *count) {
    return sslObject(reference) ? copyCiphers(mbedtls_ssl_list_ciphersuites(), output, count)
                                : errSecParam;
}
OSStatus SSLGetNumberEnabledCiphers(SSLContextRef reference, size_t *count) {
    MineSSLContext *v = sslObject(reference);
    if (!v || !count)
        return errSecParam;
    *count = cipherCount(v->ciphers ?: mbedtls_ssl_list_ciphersuites());
    return 0;
}
OSStatus SSLGetEnabledCiphers(SSLContextRef reference, SSLCipherSuite *output, size_t *count) {
    MineSSLContext *v = sslObject(reference);
    return v ? copyCiphers(v->ciphers ?: mbedtls_ssl_list_ciphersuites(), output, count)
             : errSecParam;
}
OSStatus SSLSetEnabledCiphers(SSLContextRef reference, const SSLCipherSuite *ciphers,
                              size_t count) {
    MineSSLContext *v = sslObject(reference);
    if (!v || !ciphers || !count || count > SIZE_MAX / sizeof(int) - 1)
        return errSecParam;
    int *list = calloc(count + 1, sizeof(*list));
    if (!list)
        return errSecAllocate;
    const int *supported = mbedtls_ssl_list_ciphersuites();
    for (size_t i = 0; i < count; i++) {
        BOOL found = NO;
        for (size_t j = 0; supported[j]; j++)
            if (supported[j] == ciphers[i]) {
                found = YES;
                break;
            }
        if (!found) {
            free(list);
            return errSSLBadCipherSuite;
        }
        list[i] = ciphers[i];
    }
    [v->lock lock];
    OSStatus status = v->configured ? errSecParam : 0;
    if (!status) {
        free(v->ciphers);
        v->ciphers = list;
        list = NULL;
    }
    [v->lock unlock];
    free(list);
    return status;
}
OSStatus SSLGetNegotiatedCipher(SSLContextRef reference, SSLCipherSuite *cipher) {
    MineSSLContext *v = sslObject(reference);
    if (!v || !cipher)
        return errSecParam;
    *cipher = 0;
    if (v->sessionState != kSSLConnected)
        return errSSLNegotiation;
    const char *name = mbedtls_ssl_get_ciphersuite(&v->tls);
    *cipher = (SSLCipherSuite)mbedtls_ssl_get_ciphersuite_id(name);
    return *cipher ? 0 : errSSLNegotiation;
}
OSStatus SSLSetALPNProtocols(SSLContextRef reference, CFArrayRef protocols) {
    MineSSLContext *v = sslObject(reference);
    if (!v || ![(id)protocols isKindOfClass:NSArray.class])
        return errSecParam;
    NSArray *array = (NSArray *)protocols;
    char **names = calloc(array.count + 1, sizeof(*names));
    if (!names)
        return errSecAllocate;
    OSStatus status = 0;
    size_t i = 0;
    for (id item in array) {
        if (![item isKindOfClass:NSString.class]) {
            status = errSecParam;
            break;
        }
        NSData *bytes = [item dataUsingEncoding:NSISOLatin1StringEncoding];
        if (!bytes.length || bytes.length > 255 || memchr(bytes.bytes, 0, bytes.length)) {
            status = errSecParam;
            break;
        }
        names[i] = calloc(bytes.length + 1, 1);
        if (!names[i]) {
            status = errSecAllocate;
            break;
        }
        memcpy(names[i++], bytes.bytes, bytes.length);
    }
    [v->lock lock];
    if (v->configured)
        status = errSecParam;
    if (!status) {
        if (v->alpnNames) {
            for (size_t n = 0; v->alpnNames[n]; n++)
                free(v->alpnNames[n]);
            free(v->alpnNames);
        }
        [v->alpn release];
        v->alpn = [array copy];
        v->alpnNames = names;
        names = NULL;
    }
    [v->lock unlock];
    if (names) {
        for (size_t n = 0; names[n]; n++)
            free(names[n]);
        free(names);
    }
    return status;
}
OSStatus SSLCopyALPNProtocols(SSLContextRef reference, CFArrayRef *protocols) {
    MineSSLContext *v = sslObject(reference);
    if (!v || !protocols)
        return errSecParam;
    *protocols = NULL;
    const char *name = v->configured ? mbedtls_ssl_get_alpn_protocol(&v->tls) : NULL;
    if (name) {
        NSString *text = [[[NSString alloc] initWithBytes:name
                                                   length:strlen(name)
                                                 encoding:NSISOLatin1StringEncoding] autorelease];
        *protocols = (CFArrayRef)[@[ text ] copy];
    } else
        *protocols = (CFArrayRef)[NSArray new];
    return 0;
}
OSStatus SSLSetClientSideAuthenticate(SSLContextRef reference, SSLAuthenticate mode) {
    MineSSLContext *v = sslObject(reference);
    if (!v || mode > kTryAuthenticate || mode < kNeverAuthenticate)
        return errSecParam;
    [v->lock lock];
    OSStatus status = v->configured ? errSecParam : 0;
    if (!status)
        v->authenticate = mode;
    [v->lock unlock];
    return status;
}
OSStatus SSLSetDiffieHellmanParams(SSLContextRef reference, const void *bytes, size_t count) {
    MineSSLContext *v = sslObject(reference);
    if (!v || (count && !bytes))
        return errSecParam;
    [v->lock lock];
    OSStatus status = v->configured ? errSecParam : 0;
    if (!status) {
        mbedtls_dhm_free(&v->dh);
        mbedtls_dhm_init(&v->dh);
        if (count)
            status = tlsStatus(v, mbedtls_dhm_parse_dhm(&v->dh, bytes, count));
    }
    [v->lock unlock];
    return status;
}
OSStatus SSLSetCertificate(SSLContextRef reference, CFArrayRef certificates) {
    MineSSLContext *v = sslObject(reference);
    if (!v || (certificates && ![(id)certificates isKindOfClass:NSArray.class]))
        return errSecParam;
    [v->lock lock];
    OSStatus status = 0;
    NSArray *array = (NSArray *)certificates;
    BOOL atRequest = v->configured &&
                     v->tls.MBEDTLS_PRIVATE(state) == MBEDTLS_SSL_CLIENT_CERTIFICATE &&
                     v->certificateRequested;
    if (v->configured && !atRequest) {
        [v->lock unlock];
        return errSecParam;
    }
    mbedtls_x509_crt chain;
    mbedtls_pk_context key;
    mbedtls_x509_crt_init(&chain);
    mbedtls_pk_init(&key);
    if (array.count) {
        id identity = array[0];
        if (CFGetTypeID((CFTypeRef)identity) != SecIdentityGetTypeID())
            status = errSecParam;
        NSMutableData *der =
            status ? nil
                   : mineSecKeyCopyPrivateDER(mineSecIdentityPrivateKey((SecIdentityRef)identity));
        if (!status && !der)
            status = errSecDecode;
        if (!status)
            status = tlsStatus(
                v, mbedtls_pk_parse_key(&key, der.bytes, der.length, NULL, 0, tlsRandom, NULL));
        if (der) {
            mineSecClear(der.mutableBytes, der.length);
            [der release];
        }
        NSArray *own = status ? nil : mineSecIdentityCertificates((SecIdentityRef)identity);
        NSMutableArray *all = [NSMutableArray array];
        if (own.count)
            [all addObject:own[0]];
        for (NSUInteger i = 1; i < array.count; i++)
            [all addObject:array[i]];
        if (array.count == 1 && own.count > 1)
            for (NSUInteger i = 1; i < own.count; i++)
                [all addObject:own[i]];
        for (id certificate in all) {
            CFDataRef bytes = SecCertificateCopyData((SecCertificateRef)certificate);
            if (!bytes) {
                status = errSecParam;
                break;
            }
            if (!status)
                status = tlsStatus(v, mbedtls_x509_crt_parse_der(&chain, CFDataGetBytePtr(bytes),
                                                                 CFDataGetLength(bytes)));
            CFRelease(bytes);
            if (status)
                break;
        }
        if (!status)
            status = tlsStatus(v, mbedtls_pk_check_pair(&chain.pk, &key, tlsRandom, NULL));
    }
    if (!status) {
        mbedtls_x509_crt_free(&v->ownCertificates);
        v->ownCertificates = chain;
        memset(&chain, 0, sizeof(chain));
        mbedtls_pk_free(&v->ownKey);
        v->ownKey = key;
        memset(&key, 0, sizeof(key));
        if (atRequest) {
            mbedtls_ssl_conf_own_cert(&v->config, NULL, NULL);
            if (v->ownCertificates.raw.len)
                status = tlsStatus(
                    v, mbedtls_ssl_conf_own_cert(&v->config, &v->ownCertificates, &v->ownKey));
        }
    }
    mbedtls_x509_crt_free(&chain);
    mbedtls_pk_free(&key);
    [v->lock unlock];
    return status;
}
OSStatus SSLCopyPeerTrust(SSLContextRef reference, SecTrustRef *trust) {
    MineSSLContext *v = sslObject(reference);
    if (!v || !trust)
        return errSecParam;
    *trust = NULL;
    [v->lock lock];
    OSStatus status = makePeerTrust(v);
    if (!status)
        *trust = (SecTrustRef)CFRetain(v->peerTrust);
    [v->lock unlock];
    return status;
}
OSStatus SSLGetSessionState(SSLContextRef reference, SSLSessionState *state) {
    MineSSLContext *v = sslObject(reference);
    if (!v || !state)
        return errSecParam;
    *state = v->sessionState;
    return 0;
}
OSStatus SSLGetBufferedReadSize(SSLContextRef reference, size_t *size) {
    MineSSLContext *v = sslObject(reference);
    if (!v || !size)
        return errSecParam;
    *size = mbedtls_ssl_get_bytes_avail(&v->tls);
    return 0;
}
OSStatus SSLHandshake(SSLContextRef reference) {
    MineSSLContext *v = sslObject(reference);
    if (!v)
        return errSecParam;
    [v->lock lock];
    OSStatus status = 0;
    if (v->sessionState == kSSLConnected)
        goto done;
    if (v->sessionState == kSSLClosed || v->sessionState == kSSLAborted) {
        status = v->sessionState == kSSLClosed ? errSSLClosedGraceful : errSSLClosedAbort;
        goto done;
    }
    if ((status = configure(v)))
        goto done;
    while (!mbedtls_ssl_is_handshake_over(&v->tls)) {
        if (v->side == kSSLClientSide && v->options[kSSLSessionOptionBreakOnCertRequested] &&
            !v->certificateRequested &&
            v->tls.MBEDTLS_PRIVATE(state) == MBEDTLS_SSL_CLIENT_CERTIFICATE &&
            v->tls.MBEDTLS_PRIVATE(handshake)->client_auth) {
            v->certificateRequested = YES;
            status = errSSLClientCertRequested;
            goto done;
        }
        int step = mbedtls_ssl_handshake_step(&v->tls);
        if (step) {
            status = tlsStatus(v, step);
            goto done;
        }
        if (peerCertificate(v) && !v->peerNotified) {
            v->peerNotified = YES;
            status = makePeerTrust(v);
            if (status)
                goto done;
            BOOL pause = v->options[v->side == kSSLClientSide ? kSSLSessionOptionBreakOnServerAuth
                                                              : kSSLSessionOptionBreakOnClientAuth];
            if (pause) {
                status = errSSLPeerAuthCompleted;
                goto done;
            }
            if ((status = defaultPeerVerification(v))) {
                v->sessionState = kSSLAborted;
                goto done;
            }
        }
    }
    if (!v->peerNotified && (status = defaultPeerVerification(v))) {
        v->sessionState = kSSLAborted;
        goto done;
    }
    v->sessionState = kSSLConnected;
done:
    [v->lock unlock];
    return status;
}
OSStatus SSLRead(SSLContextRef reference, void *bytes, size_t count, size_t *processed) {
    if (processed)
        *processed = 0;
    MineSSLContext *v = sslObject(reference);
    if (!v || !processed || (count && !bytes))
        return errSecParam;
    [v->lock lock];
    OSStatus status = SSLHandshake(reference);
    if (!status && count) {
        int n = mbedtls_ssl_read(&v->tls, bytes, count > INT_MAX ? INT_MAX : count);
        if (n > 0)
            *processed = n;
        else
            status = tlsStatus(v, n ? n : MBEDTLS_ERR_SSL_CONN_EOF);
    }
    [v->lock unlock];
    return status;
}
OSStatus SSLWrite(SSLContextRef reference, const void *bytes, size_t count, size_t *processed) {
    if (processed)
        *processed = 0;
    MineSSLContext *v = sslObject(reference);
    if (!v || !processed || (count && !bytes))
        return errSecParam;
    [v->lock lock];
    OSStatus status = SSLHandshake(reference);
    if (!status && count) {
        int n = mbedtls_ssl_write(&v->tls, bytes,
                                  count > MBEDTLS_SSL_OUT_CONTENT_LEN ? MBEDTLS_SSL_OUT_CONTENT_LEN
                                                                      : count);
        if (n >= 0)
            *processed = n;
        else
            status = tlsStatus(v, n);
    }
    [v->lock unlock];
    return status;
}
OSStatus SSLClose(SSLContextRef reference) {
    MineSSLContext *v = sslObject(reference);
    if (!v)
        return errSecParam;
    [v->lock lock];
    OSStatus status = 0;
    if (v->configured && v->sessionState != kSSLClosed && v->sessionState != kSSLAborted)
        status = tlsStatus(v, mbedtls_ssl_close_notify(&v->tls));
    if (!status)
        v->sessionState = kSSLClosed;
    [v->lock unlock];
    return status;
}
