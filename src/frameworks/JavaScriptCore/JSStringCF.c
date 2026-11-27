/* SPDX-License-Identifier: MIT */
#include <JavaScriptCore/JSStringRef.h>
#include <stdlib.h>


JSStringRef JSStringCreateWithCFString(CFStringRef string) {
    if (!string)
        return NULL;

    CFIndex length = CFStringGetLength(string);
    if (length < 0 || (size_t)length > SIZE_MAX / sizeof(UniChar))
        return NULL;

    const UniChar *direct = CFStringGetCharactersPtr(string);
    if (direct || length == 0)
        return JSStringCreateWithCharacters(direct, (size_t)length);

    UniChar small[128];
    UniChar *buffer = length <= 128 ? small : malloc((size_t)length * sizeof(*buffer));
    if (!buffer)
        return NULL;

    CFStringGetCharacters(string, CFRangeMake(0, length), buffer);
    JSStringRef result = JSStringCreateWithCharacters(buffer, (size_t)length);
    if (buffer != small)
        free(buffer);
    return result;
}
