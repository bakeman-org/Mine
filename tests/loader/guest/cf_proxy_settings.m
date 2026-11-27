/* SPDX-License-Identifier: MIT */
#include <CoreServices/CoreServices.h>
#include <stdio.h>
#include <string.h>
#include <errno.h>

int main(int argc, char **argv) {
    errno = 0;
    CFDictionaryRef settings = CFNetworkCopySystemProxySettings();
    if (argc == 2) {
        int expected = !strcmp(argv[1], "invalid-port") ? EINVAL :
                       !strcmp(argv[1], "unsupported-protocol") ? ENOTSUP : 0;
        if (!expected) return 4;
        if (settings) { CFRelease(settings); return 5; }
        if (errno != expected) return 6;
        puts("snapshot=unavailable, Mine proxy configuration error");
        return 0;
    }
    if (argc != 1) return 7;
    if (!settings) return 1;
    CFStringRef keys[] = {kCFNetworkProxiesHTTPEnable, kCFNetworkProxiesHTTPProxy,
                          kCFNetworkProxiesHTTPPort};
    const char *names[] = {"HTTPEnable", "HTTPProxy", "HTTPPort"};
    for (int i = 0; i < 3; ++i) {
        char key[32];
        if (!CFStringGetCString(keys[i], key, sizeof(key), kCFStringEncodingUTF8) ||
            strcmp(key, names[i])) return 2;
    }
    CFNumberRef enabled = CFDictionaryGetValue(settings, keys[0]);
    CFStringRef host = CFDictionaryGetValue(settings, keys[1]);
    CFNumberRef port = CFDictionaryGetValue(settings, keys[2]);
    int on = -1, value = -1;
    char name[4096] = {0};
    if ((enabled && !CFNumberGetValue(enabled, kCFNumberIntType, &on)) ||
        (port && !CFNumberGetValue(port, kCFNumberIntType, &value)) ||
        (host && !CFStringGetCString(host, name, sizeof(name)-1, kCFStringEncodingUTF8))) return 3;
    printf("snapshot=present enable=%d host=%s port=%d\n",on,host ? name : "(absent)",value);
    if (host && port) printf("vlc=http://%s:%d\n",name,value);
    else puts("vlc=none");
    CFRelease(settings);
    return 0;
}
