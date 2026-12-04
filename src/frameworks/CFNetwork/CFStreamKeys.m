/* SPDX-License-Identifier: MIT -- CFStream/CFHTTP property keys and SOCKS/SSL
 * security-level constants. Values follow the documented public identifiers so
 * clients that compare or persist them keep working. */
#import <CFNetwork/CFNetwork.h>
#import <Foundation/NSString.h>

/* ---- HTTP protocol versions ------------------------------------------- */
const CFStringRef kCFHTTPVersion1_0 = (CFStringRef)@"HTTP/1.0";
const CFStringRef kCFHTTPVersion1_1 = (CFStringRef)@"HTTP/1.1";
const CFStringRef kCFHTTPVersion2_0 = (CFStringRef)@"HTTP/2.0";

/* ---- Stream property keys --------------------------------------------- */
const CFStringRef kCFStreamPropertySocketSecurityLevel = (CFStringRef)@"kCFStreamPropertySocketSecurityLevel";
const CFStringRef kCFStreamPropertySSLPeerTrust = (CFStringRef)@"kCFStreamPropertySSLPeerTrust";
const CFStringRef kCFStreamPropertySSLSettings = (CFStringRef)@"kCFStreamPropertySSLSettings";
const CFStringRef kCFStreamPropertySSLContext = (CFStringRef)@"kCFStreamPropertySSLContext";
const CFStringRef kCFStreamPropertyShouldCloseNativeSocket = (CFStringRef)@"kCFStreamPropertyShouldCloseNativeSocket";
const CFStringRef kCFStreamPropertySocketNativeHandle = (CFStringRef)@"kCFStreamPropertySocketNativeHandle";
const CFStringRef kCFStreamPropertyPeerAddress = (CFStringRef)@"kCFStreamPropertyPeerAddress";
const CFStringRef kCFStreamPropertyLocalAddress = (CFStringRef)@"kCFStreamPropertyLocalAddress";
const CFStringRef kCFStreamPropertyProxy = (CFStringRef)@"kCFStreamPropertyProxy";

/* ---- SOCKS stream properties ----------------------------------------- */
const CFStringRef kCFStreamPropertySOCKSProxy = (CFStringRef)@"kCFStreamPropertySOCKSProxy";
const CFStringRef kCFStreamPropertySOCKSProxyHost = (CFStringRef)@"kCFStreamPropertySOCKSProxyHost";
const CFStringRef kCFStreamPropertySOCKSProxyPort = (CFStringRef)@"kCFStreamPropertySOCKSProxyPort";
const CFStringRef kCFStreamPropertySOCKSVersion = (CFStringRef)@"kCFStreamPropertySOCKSVersion";
const CFStringRef kCFStreamPropertySOCKSUser = (CFStringRef)@"kCFStreamPropertySOCKSUser";
const CFStringRef kCFStreamPropertySOCKSPassword = (CFStringRef)@"kCFStreamPropertySOCKSPassword";

const CFStringRef kCFStreamSocketSOCKSVersion4 = (CFStringRef)@"kCFStreamSocketSOCKSVersion4";
const CFStringRef kCFStreamSocketSOCKSVersion5 = (CFStringRef)@"kCFStreamSocketSOCKSVersion5";
const CFStringRef kCFStreamSocketSOCKSProxy = (CFStringRef)@"kCFStreamSocketSOCKSProxy";
const CFStringRef kCFStreamSocketSecurityLevelNone = (CFStringRef)@"kCFStreamSocketSecurityLevelNone";
