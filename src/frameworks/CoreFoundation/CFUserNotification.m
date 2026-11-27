/* SPDX-License-Identifier: MIT */
#import <CoreFoundation/CoreFoundation.h>
#import <Foundation/Foundation.h>
#include <dlfcn.h>
#include <math.h>

SInt32 CFUserNotificationDisplayAlert(CFTimeInterval timeout, CFOptionFlags flags,
    CFURLRef icon, CFURLRef sound, CFURLRef localization, CFStringRef header, CFStringRef message,
    CFStringRef defaultTitle, CFStringRef alternateTitle, CFStringRef otherTitle, CFOptionFlags *response) {
    (void)sound; // Reserved by the public API.
    if (response) *response = kCFUserNotificationCancelResponse;
    if (!isfinite(timeout) || timeout < 0 || !header || CFGetTypeID(header) != CFStringGetTypeID() ||
        (icon && (CFGetTypeID(icon) != CFURLGetTypeID() || ![(NSURL *)icon isFileURL])) ||
        (localization && (CFGetTypeID(localization) != CFURLGetTypeID() || ![(NSURL *)localization isFileURL])))
        return -50;
    CFStringRef strings[] = {message, defaultTitle, alternateTitle, otherTitle};
    for (size_t i = 0; i < sizeof(strings) / sizeof(strings[0]); ++i)
        if (strings[i] && CFGetTypeID(strings[i]) != CFStringGetTypeID()) return -50;
    typedef SInt32 (*Alert)(CFTimeInterval, CFOptionFlags, NSURL *, NSURL *, NSString *, NSString *,
                            NSString *, NSString *, NSString *, CFOptionFlags *);
    Alert display = (Alert)dlsym(RTLD_DEFAULT, "mine_appkit_display_user_alert");
    if (!display) {
        void *appKit = dlopen("/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit",
                              RTLD_LAZY | RTLD_LOCAL);
        if (appKit) display = (Alert)dlsym(appKit, "mine_appkit_display_user_alert");
    }
    return display ? display(timeout, flags, (id)icon, (id)localization, (id)header, (id)message,
                             (id)defaultTitle, (id)alternateTitle, (id)otherTitle, response) : -4;
}
