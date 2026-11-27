/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreFoundation/CFString.h>
#include <CoreFoundation/CFURL.h>

enum {
    kCFUserNotificationStopAlertLevel = 0, kCFUserNotificationNoteAlertLevel = 1,
    kCFUserNotificationCautionAlertLevel = 2, kCFUserNotificationPlainAlertLevel = 3,
    kCFUserNotificationDefaultResponse = 0, kCFUserNotificationAlternateResponse = 1,
    kCFUserNotificationOtherResponse = 2, kCFUserNotificationCancelResponse = 3,
    kCFUserNotificationNoDefaultButtonFlag = 1UL << 5,
};
#ifdef __cplusplus
extern "C" {
#endif
SInt32 CFUserNotificationDisplayAlert(CFTimeInterval, CFOptionFlags, CFURLRef icon,
    CFURLRef sound, CFURLRef localization, CFStringRef header, CFStringRef message,
    CFStringRef defaultTitle, CFStringRef alternateTitle, CFStringRef otherTitle, CFOptionFlags *response);
#ifdef __cplusplus
}
#endif
