/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreFoundation/CFString.h>
#include <JavaScriptCore/JSBase.h>

typedef uint16_t JSChar;

#ifdef __cplusplus
extern "C" {
#endif
JSStringRef JSStringCreateWithCharacters(const JSChar *characters, size_t length);
JSStringRef JSStringCreateWithUTF8CString(const char *string);
JSStringRef JSStringCreateWithCFString(CFStringRef string);
JSStringRef JSStringRetain(JSStringRef string);
void JSStringRelease(JSStringRef string);
size_t JSStringGetLength(JSStringRef string);
const JSChar *JSStringGetCharactersPtr(JSStringRef string);
size_t JSStringGetMaximumUTF8CStringSize(JSStringRef string);
size_t JSStringGetUTF8CString(JSStringRef string, char *buffer, size_t bufferSize);
bool JSStringIsEqual(JSStringRef left, JSStringRef right);
bool JSStringIsEqualToUTF8CString(JSStringRef left, const char *right);
#ifdef __cplusplus
}
#endif
