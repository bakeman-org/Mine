/* SPDX-License-Identifier: MIT -- independent, real CF/device/profile queries. */
#include <MobileGestalt/MobileGestalt.h>
#include <mine/guest_identity.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

CFTypeRef MGCopyAnswer(CFStringRef question) {
    if (!question || CFGetTypeID(question) != CFStringGetTypeID())
        return NULL;
    char key[64];
    if (!CFStringGetCString(question, key, sizeof(key), kCFStringEncodingUTF8) ||
        CFStringGetLength(question) != (CFIndex)strlen(key))
        return NULL;
    const char *value = NULL;
    char text[256];
    if (!strcmp(key, "ProductVersion")) {
        const struct mine_guest_identity *profile = mine_guest_identity_profile();
        int length = snprintf(text, sizeof(text), "%u.%u.%u", profile->mac_major,
                              profile->mac_minor, profile->mac_patch);
        if (length < 0 || (size_t)length >= sizeof(text))
            return NULL;
        value = text;
    } else if (!strcmp(key, "BuildVersion")) {
        value = mine_guest_identity_profile()->build;
    } else if (!strcmp(key, "CPUArchitecture")) {
        value = mine_guest_identity_profile()->machine;
    } else if (!strcmp(key, "UserAssignedDeviceName")) {
        if (gethostname(text, sizeof(text)) != 0)
            return NULL;
        text[sizeof(text) - 1] = 0;
        value = text;
    }
    if (!value || !value[0])
        return NULL;
    /* Copy bytes into a caller-owned CF string; no borrowed stack/profile or
     * autoreleased result escapes, and the caller retains its input key. */
    return CFStringCreateWithCString(NULL, value, kCFStringEncodingUTF8);
}
