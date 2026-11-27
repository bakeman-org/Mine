/* SPDX-License-Identifier: MIT -- public SecureTransport ABI, independently implemented. */
#pragma once
#include <CoreFoundation/CFArray.h>
#include <Security/CipherSuite.h>
#include <Security/SecBase.h>
#include <Security/SecTrust.h>
#include <stddef.h>
#include <stdint.h>
typedef struct SSLContext *SSLContextRef;
typedef const void *SSLConnectionRef;
typedef enum {
    kSSLProtocolUnknown = 0,
    kSSLProtocol2 = 1,
    kSSLProtocol3 = 2,
    kSSLProtocol3Only = 3,
    kTLSProtocol1 = 4,
    kTLSProtocol1Only = 5,
    kSSLProtocolAll = 6,
    kTLSProtocol11 = 7,
    kTLSProtocol12 = 8,
    kDTLSProtocol1 = 9
} SSLProtocol;
typedef enum { kSSLServerSide = 0, kSSLClientSide = 1 } SSLProtocolSide;
typedef enum { kSSLStreamType = 0, kSSLDatagramType = 1 } SSLConnectionType;
typedef enum {
    kSSLIdle = 0,
    kSSLHandshake = 1,
    kSSLConnected = 2,
    kSSLClosed = 3,
    kSSLAborted = 4
} SSLSessionState;
typedef enum {
    kNeverAuthenticate = 0,
    kAlwaysAuthenticate = 1,
    kTryAuthenticate = 2
} SSLAuthenticate;
typedef enum {
    kSSLSessionOptionBreakOnServerAuth = 0,
    kSSLSessionOptionBreakOnCertRequested = 1,
    kSSLSessionOptionBreakOnClientAuth = 2,
    kSSLSessionOptionFalseStart = 3,
    kSSLSessionOptionSendOneByteRecord = 4,
    kSSLSessionOptionAllowServerIdentityChange = 5,
    kSSLSessionOptionFallback = 6,
    kSSLSessionOptionBreakOnClientHello = 7,
    kSSLSessionOptionAllowRenegotiation = 8,
    kSSLSessionOptionEnableSessionTickets = 9
} SSLSessionOption;
typedef OSStatus (*SSLReadFunc)(SSLConnectionRef, void *, size_t *);
typedef OSStatus (*SSLWriteFunc)(SSLConnectionRef, const void *, size_t *);
enum {
    errSSLProtocol = -9800,
    errSSLNegotiation = -9801,
    errSSLFatalAlert = -9802,
    errSSLWouldBlock = -9803,
    errSSLSessionNotFound = -9804,
    errSSLClosedGraceful = -9805,
    errSSLClosedAbort = -9806,
    errSSLXCertChainInvalid = -9807,
    errSSLBadCert = -9808,
    errSSLCrypto = -9809,
    errSSLInternal = -9810,
    errSSLUnknownRootCert = -9812,
    errSSLNoRootCert = -9813,
    errSSLCertExpired = -9814,
    errSSLCertNotYetValid = -9815,
    errSSLClosedNoNotify = -9816,
    errSSLBufferOverflow = -9817,
    errSSLBadCipherSuite = -9818,
    errSSLPeerHandshakeFail = -9824,
    errSSLPeerAuthCompleted = -9841,
    errSSLClientCertRequested = -9842,
    errSSLConnectionRefused = -9844
};
#define errSSLServerAuthCompleted errSSLPeerAuthCompleted
#define errSSLClientAuthCompleted errSSLPeerAuthCompleted
#ifdef __cplusplus
extern "C" {
#endif
CFTypeID SSLContextGetTypeID(void);
SSLContextRef SSLCreateContext(CFAllocatorRef, SSLProtocolSide, SSLConnectionType);
OSStatus SSLSetIOFuncs(SSLContextRef, SSLReadFunc, SSLWriteFunc);
OSStatus SSLSetConnection(SSLContextRef, SSLConnectionRef);
OSStatus SSLGetConnection(SSLContextRef, SSLConnectionRef *);
OSStatus SSLSetPeerDomainName(SSLContextRef, const char *, size_t);
OSStatus SSLGetPeerDomainNameLength(SSLContextRef, size_t *);
OSStatus SSLGetPeerDomainName(SSLContextRef, char *, size_t *);
OSStatus SSLSetSessionOption(SSLContextRef, SSLSessionOption, Boolean);
OSStatus SSLGetSessionOption(SSLContextRef, SSLSessionOption, Boolean *);
OSStatus SSLSetProtocolVersionMin(SSLContextRef, SSLProtocol);
OSStatus SSLSetProtocolVersionMax(SSLContextRef, SSLProtocol);
OSStatus SSLGetProtocolVersionMin(SSLContextRef, SSLProtocol *);
OSStatus SSLGetProtocolVersionMax(SSLContextRef, SSLProtocol *);
OSStatus SSLGetNegotiatedProtocolVersion(SSLContextRef, SSLProtocol *);
OSStatus SSLGetNumberSupportedCiphers(SSLContextRef, size_t *);
OSStatus SSLGetSupportedCiphers(SSLContextRef, SSLCipherSuite *, size_t *);
OSStatus SSLGetNumberEnabledCiphers(SSLContextRef, size_t *);
OSStatus SSLGetEnabledCiphers(SSLContextRef, SSLCipherSuite *, size_t *);
OSStatus SSLSetEnabledCiphers(SSLContextRef, const SSLCipherSuite *, size_t);
OSStatus SSLGetNegotiatedCipher(SSLContextRef, SSLCipherSuite *);
OSStatus SSLSetALPNProtocols(SSLContextRef, CFArrayRef);
OSStatus SSLCopyALPNProtocols(SSLContextRef, CFArrayRef *);
OSStatus SSLSetCertificate(SSLContextRef, CFArrayRef);
OSStatus SSLSetClientSideAuthenticate(SSLContextRef, SSLAuthenticate);
OSStatus SSLSetDiffieHellmanParams(SSLContextRef, const void *, size_t);
OSStatus SSLCopyPeerTrust(SSLContextRef, SecTrustRef *);
OSStatus SSLGetSessionState(SSLContextRef, SSLSessionState *);
OSStatus SSLGetBufferedReadSize(SSLContextRef, size_t *);
OSStatus SSLHandshake(SSLContextRef);
OSStatus SSLRead(SSLContextRef, void *, size_t, size_t *);
OSStatus SSLWrite(SSLContextRef, const void *, size_t, size_t *);
OSStatus SSLClose(SSLContextRef);
#ifdef __cplusplus
}
#endif
