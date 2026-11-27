/* SPDX-License-Identifier: MIT */
#include "cocoa_check.h"
#import <CoreFoundation/CoreFoundation.h>
#include <limits.h>
#import <Foundation/NSString.h>
#include <dlfcn.h>
#import <objc/runtime.h>
#include <stdio.h>
#include <string.h>

static CFStringRef const ascii = CFSTR("Mine");
static CFStringRef const unicode = CFSTR("桥😀");
static CFStringRef const embedded = CFSTR("A\0B");

int main(int argc, char **argv) {
    if (argc > 1) {
        CFStringRef value = CFPreferencesCopyAppValue(CFSTR("language"), kCFPreferencesCurrentApplication);
        char bytes[16];
        CHECK(value && !CFStringGetCStringPtr(value, kCFStringEncodingUTF8));
        CHECK(CFStringGetCString(value, bytes, sizeof(bytes), kCFStringEncodingUTF8));
        CHECK(!strcmp(bytes, "中文"));
        CHECK(CFStringGetMaximumSizeForEncoding(CFStringGetLength(value), kCFStringEncodingUTF8) == 6);
        CFRelease(value);
        CHECK(!CFPreferencesCopyAppValue(CFSTR("absent"), kCFPreferencesCurrentApplication));
        CHECK(!CFPreferencesCopyAppValue(CFSTR("language"), CFSTR("org.mine.other")));
        const char *directory = getenv("XDG_DATA_HOME");
        if (directory) {
            char *initial = strdup(directory), *empty = NULL;
            CHECK(initial && asprintf(&empty, "%s/other-preferences", initial) > 0);
            CHECK(!setenv("XDG_DATA_HOME", empty, 1));
            CHECK(!CFPreferencesCopyValue(CFSTR("language"), kCFPreferencesCurrentApplication,
                                          kCFPreferencesCurrentUser, kCFPreferencesAnyHost));
            CHECK(!setenv("XDG_DATA_HOME", initial, 1));
            free(empty);
            free(initial);
            CFStringRef restored = CFPreferencesCopyValue(CFSTR("language"), kCFPreferencesCurrentApplication,
                                                          kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
            CHECK(restored && CFEqual(restored, CFSTR("中文")));
            CFRelease(restored);
        }
        puts("preferences:bundle language fallback missing");
        return 0;
    }
    @autoreleasepool {
        void *cf =
            dlopen("/System/Library/Frameworks/CoreFoundation.framework/Versions/A/CoreFoundation",
                   RTLD_NOW | RTLD_NOLOAD | RTLD_FIRST);
        CHECK(cf);
        CFUUIDRef uuid = CFUUIDCreate(NULL);
        CFStringRef uuidString = CFUUIDCreateString(NULL, uuid);
        CFRelease(uuid);
        char uuidBytes[37];
        CHECK(CFStringGetCString(uuidString, uuidBytes, 37, kCFStringEncodingUTF8));
        CHECK(strlen(uuidBytes) == 36 && uuidBytes[14] == '4' && uuidBytes[23] == '-');
        CFRelease(uuidString);
        UInt8 partial[8] = {0};
        CFIndex used = -1;
        CHECK(CFStringGetBytes(unicode, CFRangeMake(0, 3), kCFStringEncodingUTF8, 0, 0,
                               partial, 6, &used) == 1 && used == 3);
        CHECK(!memcmp(partial, "桥", 3) && partial[3] == 0);
        CHECK(CFStringGetBytes(unicode, CFRangeMake(0, 3), kCFStringEncodingUTF8, 0, 0,
                               NULL, 0, &used) == 3 && used == 7);
        CFURLRef url = CFURLCreateWithFileSystemPath(NULL, CFSTR("/dev/null"), kCFURLPOSIXPathStyle, 0);
        CFReadStreamRef stream = CFReadStreamCreateWithFile(NULL, url);
        CFRelease(url);
        CHECK(CFReadStreamOpen(stream) && CFReadStreamRead(stream, partial, sizeof(partial)) == 0);
        CFReadStreamClose(stream);
        CFRelease(stream);
        CHECK(kCFCoreFoundationVersionNumber == 1443.13);
        CHECK(dlsym(cf, "OBJC_CLASS_$_NSDictionary") == (void *)objc_getClass("NSDictionary"));
        CHECK(dlsym(cf, "OBJC_CLASS_$_NSUserDefaults") == (void *)objc_getClass("NSUserDefaults"));
        CHECK(!dlerror());
        CHECK(!strcmp(CFStringGetCStringPtr(ascii, kCFStringEncodingUTF8), "Mine"));
        CHECK(!CFStringGetCStringPtr(unicode, kCFStringEncodingUTF8));
        CHECK(CFStringGetMaximumSizeForEncoding(LONG_MAX, kCFStringEncodingUTF8) == -1);
        Class storage = (Class)dlsym(cf, "__CFConstantStringClassReference");
        CHECK(storage && storage == object_getClass((id)ascii));
        CHECK(storage == object_getClass((id)unicode) && storage == object_getClass((id)embedded));
        CHECK(CFStringGetLength(ascii) == 4 && [(NSString *)ascii isEqualToString:@"Mine"]);
        CHECK(CFStringGetLength(unicode) == 3 && [(NSString *)unicode length] == 3);
        CHECK([(NSString *)unicode characterAtIndex:0] == 0x6865);
        CHECK([(NSString *)unicode characterAtIndex:1] == 0xd83d);
        CHECK([(NSString *)unicode characterAtIndex:2] == 0xde00);
        CHECK(CFStringGetLength(embedded) == 3 && [(NSString *)embedded characterAtIndex:1] == 0);
        CHECK([(NSString *)embedded characterAtIndex:2] == 'B');
        CFTypeRef held = CFRetain(unicode);
        CHECK(held == unicode);
        CFRelease(held);
        char bytes[16];
        CHECK(CFStringGetCString((CFStringRef)(NSString *)unicode, bytes, sizeof(bytes),
                                 kCFStringEncodingUTF8));
        CHECK(!strcmp(bytes, "桥😀"));
        CHECK(dlclose(cf) == 0);
    }
    puts("cfstrings:shared class ascii utf16 embedded-nul retain utf8");
    return 0;
}
