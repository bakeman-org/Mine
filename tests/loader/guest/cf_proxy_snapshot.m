/* SPDX-License-Identifier: MIT */
#include "cocoa_check.h"
#include <CoreServices/CoreServices.h>
#include <stdlib.h>
#include <string.h>

int main(void) {
    unsetenv("http_proxy");
    setenv("HTTP_PROXY", "http://ignored.example.test:8080", 1);
    CFDictionaryRef absent = CFNetworkCopySystemProxySettings();
    setenv("http_proxy", "http://client:private@proxy.example.test:3128", 1);
    CFDictionaryRef configured = CFNetworkCopySystemProxySettings();
    CFStringRef host = CFDictionaryGetValue(configured, kCFNetworkProxiesHTTPProxy);
    CFNumberRef port = CFDictionaryGetValue(configured, kCFNetworkProxiesHTTPPort);
    CHECK(absent && !CFDictionaryGetValue(absent, kCFNetworkProxiesHTTPEnable));
    CHECK(host && port);
    CFRetain(host);
    char text[64];
    memset(text, 0x55, sizeof(text));
    CHECK(!CFStringGetCString(host, text, 1, kCFStringEncodingUTF8));
    CHECK(text[1] == 0x55);

    setenv("http_proxy", "", 1);
    CFDictionaryRef disabled = CFNetworkCopySystemProxySettings();
    int value = -1;
    CHECK(CFNumberGetValue(CFDictionaryGetValue(disabled, kCFNetworkProxiesHTTPEnable),
                           kCFNumberIntType, &value) &&
          value == 0);
    CHECK(!CFDictionaryGetValue(disabled, kCFNetworkProxiesHTTPProxy));
    CHECK(!CFDictionaryGetValue(disabled, kCFNetworkProxiesHTTPPort));
    CHECK(CFNumberGetValue(port, kCFNumberSInt32Type, &value) && value == 3128);
    CFRelease(configured);
    CHECK(CFStringGetCString(host, text, sizeof(text), kCFStringEncodingUTF8));
    CHECK(!strcmp(text, "proxy.example.test"));
    CFRelease(host);
    CFRelease(disabled);
    CFRelease(absent);
    puts("proxy snapshot: independent copies, borrowed values, explicit retain and UTF-8 bounds");
    return 0;
}
