/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreFoundation/CFString.h>
#include <CoreFoundation/CFPropertyList.h>
#ifdef __cplusplus
extern "C" {
#endif
extern CFStringRef const kCFPreferencesCurrentApplication;
extern CFStringRef const kCFPreferencesAnyApplication,kCFPreferencesAnyUser,kCFPreferencesCurrentHost;
extern CFStringRef const kCFPreferencesCurrentUser,kCFPreferencesAnyHost;
CFPropertyListRef CFPreferencesCopyValue(CFStringRef key,CFStringRef application,CFStringRef user,CFStringRef host);
CFDictionaryRef CFPreferencesCopyMultiple(CFArrayRef keys,CFStringRef application,CFStringRef user,CFStringRef host);
CFArrayRef CFPreferencesCopyKeyList(CFStringRef application,CFStringRef user,CFStringRef host);
void CFPreferencesSetMultiple(CFDictionaryRef values,CFArrayRef remove,CFStringRef application,CFStringRef user,CFStringRef host);
void CFPreferencesSetAppValue(CFStringRef key,CFPropertyListRef value,CFStringRef application);
Boolean CFPreferencesAppSynchronize(CFStringRef application);
CFPropertyListRef CFPreferencesCopyAppValue(CFStringRef key, CFStringRef applicationID);
Boolean CFPreferencesGetAppBooleanValue(CFStringRef key,CFStringRef applicationID,Boolean *valid);
CFIndex CFPreferencesGetAppIntegerValue(CFStringRef key,CFStringRef applicationID,Boolean *valid);
void CFPreferencesSetValue(CFStringRef key,CFPropertyListRef value,CFStringRef applicationID,CFStringRef user,CFStringRef host);
Boolean CFPreferencesSynchronize(CFStringRef applicationID,CFStringRef user,CFStringRef host);
#ifdef __cplusplus
}
#endif
