/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <Cocoa/Cocoa.h>
#import <dlfcn.h>
#import <objc/runtime.h>

int main(void) {
    @autoreleasepool {
        void *umbrella = dlopen("/System/Library/Frameworks/Cocoa.framework/Versions/A/Cocoa",
                                RTLD_NOW | RTLD_FIRST);
        CHECK(umbrella);
        CHECK(dlsym(umbrella, "CocoaVersionNumber") == &CocoaVersionNumber);
        CHECK(CocoaVersionNumber > 0 && CocoaVersionString[0]);
        CHECK([NSFullScreenModeSetting isEqualToString:@"NSFullScreenModeSetting"]);
        CHECK(dlsym(umbrella, "OBJC_CLASS_$_NSEvent") == (void *)objc_getClass("NSEvent"));
        CHECK(dlsym(umbrella, "OBJC_CLASS_$_NSString") == (void *)objc_getClass("NSString"));

        NSString *value = [NSString stringWithUTF8String:"umbrella"];
        NSEvent *event = [NSEvent otherEventWithType:NSEventTypeApplicationDefined
                                            location:NSMakePoint(1, 2)
                                       modifierFlags:0
                                           timestamp:1
                                        windowNumber:7
                                             context:nil
                                             subtype:3
                                               data1:value.length
                                               data2:0];
        CHECK([value isEqualToString:@"umbrella"] && event.data1 == 8 && event.subtype == 3);
        CHECK(!dlclose(umbrella));
    }
    puts("cocoa-umbrella:AppKit Foundation reexports and client calls");
    return 0;
}
