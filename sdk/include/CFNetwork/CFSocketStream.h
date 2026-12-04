/* SPDX-License-Identifier: MIT -- public identifier values; behavior belongs to the stream implementation. */
#pragma once
#include <CoreFoundation/CFString.h>
CF_EXTERN_C_BEGIN
extern const CFStringRef kCFStreamSSLAllowsAnyRoot, kCFStreamSSLAllowsExpiredCertificates, kCFStreamSSLAllowsExpiredRoots;
extern const CFStringRef kCFStreamSSLCertificates, kCFStreamSSLIsServer, kCFStreamSSLLevel;
extern const CFStringRef kCFStreamSSLPeerName, kCFStreamSSLValidatesCertificateChain;

/* HTTP protocol versions. */
extern const CFStringRef kCFHTTPVersion1_0, kCFHTTPVersion1_1, kCFHTTPVersion2_0;

/* Generic stream properties. */
extern const CFStringRef kCFStreamPropertySocketSecurityLevel, kCFStreamPropertySSLPeerTrust;
extern const CFStringRef kCFStreamPropertySSLSettings, kCFStreamPropertySSLContext;
extern const CFStringRef kCFStreamPropertyShouldCloseNativeSocket, kCFStreamPropertySocketNativeHandle;
extern const CFStringRef kCFStreamPropertyPeerAddress, kCFStreamPropertyLocalAddress, kCFStreamPropertyProxy;

/* SOCKS stream properties and versions. */
extern const CFStringRef kCFStreamPropertySOCKSProxy, kCFStreamPropertySOCKSProxyHost;
extern const CFStringRef kCFStreamPropertySOCKSProxyPort, kCFStreamPropertySOCKSVersion;
extern const CFStringRef kCFStreamPropertySOCKSUser, kCFStreamPropertySOCKSPassword;
extern const CFStringRef kCFStreamSocketSOCKSVersion4, kCFStreamSocketSOCKSVersion5;
extern const CFStringRef kCFStreamSocketSOCKSProxy, kCFStreamSocketSecurityLevelNone;
CF_EXTERN_C_END
