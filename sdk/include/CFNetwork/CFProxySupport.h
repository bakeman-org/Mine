/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreFoundation/CoreFoundation.h>
#ifdef __cplusplus
extern "C" {
#endif
extern const CFStringRef kCFNetworkProxiesHTTPEnable;
extern const CFStringRef kCFNetworkProxiesHTTPProxy;
extern const CFStringRef kCFNetworkProxiesHTTPPort;
extern const CFStringRef kCFProxyHostNameKey;
extern const CFStringRef kCFProxyPasswordKey;
extern const CFStringRef kCFProxyPortNumberKey;
extern const CFStringRef kCFProxyTypeFTP;
extern const CFStringRef kCFProxyTypeHTTP;
extern const CFStringRef kCFProxyTypeHTTPS;
extern const CFStringRef kCFProxyTypeKey;
extern const CFStringRef kCFProxyTypeNone;
extern const CFStringRef kCFProxyTypeSOCKS;
extern const CFStringRef kCFProxyTypeAutoConfigurationURL;
extern const CFStringRef kCFProxyTypeAutoConfigurationJavaScript;
extern const CFStringRef kCFProxyAutoConfigurationURLKey;
extern const CFStringRef kCFProxyAutoConfigurationJavaScriptKey;
extern const CFStringRef kCFProxyUsernameKey;
extern const CFStringRef kCFNetworkProxiesExceptionsList;
extern const CFStringRef kCFNetworkProxiesProxyAutoConfigEnable;
extern const CFStringRef kCFNetworkProxiesProxyAutoConfigJavaScript;
extern const CFStringRef kCFNetworkProxiesProxyAutoConfigURLString;
extern const CFStringRef kCFNetworkProxiesHTTPSEnable;
extern const CFStringRef kCFNetworkProxiesHTTPSProxy;
extern const CFStringRef kCFNetworkProxiesHTTPSPort;
extern const CFStringRef kCFNetworkProxiesFTPEnable;
extern const CFStringRef kCFNetworkProxiesFTPProxy;
extern const CFStringRef kCFNetworkProxiesFTPPort;
extern const CFStringRef kCFNetworkProxiesSOCKSEnable;
extern const CFStringRef kCFNetworkProxiesSOCKSProxy;
extern const CFStringRef kCFNetworkProxiesSOCKSPort;
extern const CFStringRef kCFNetworkProxiesExcludeSimpleHostnames;
CFDictionaryRef CFNetworkCopySystemProxySettings(void);
CFArrayRef CFNetworkCopyProxiesForURL(CFURLRef,CFDictionaryRef);
CFArrayRef CFNetworkCopyProxiesForAutoConfigurationScript(CFStringRef proxyAutoConfigurationScript,
    CFURLRef targetURL,CFErrorRef *error);
typedef void (*CFNetworkProxyAutoConfigCallback)(void *clientInfo, CFStringRef proxyList, CFErrorRef error);
void CFNetworkExecuteProxyAutoConfigurationURL(CFURLRef pacFileURL, CFURLRef targetURL,
    CFNetworkProxyAutoConfigCallback callback, void *clientInfo);
#ifdef __cplusplus
}
#endif
