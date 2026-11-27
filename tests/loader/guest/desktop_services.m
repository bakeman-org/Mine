/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
#import <CoreGraphics/CoreGraphics.h>
#include <unistd.h>
// Like the VLC plug-in, a client can install its own methods on the AppKit class.
@interface NSSound (Probe)
+ (BOOL)mineCategoryLoaded;
@end
@implementation NSSound (Probe)
+ (BOOL)mineCategoryLoaded {
    return self == NSSound.class;
}
@end
int main(int argc, char **argv) {
    @autoreleasepool {
        CHECK([NSSound mineCategoryLoaded]);
        NSRunningApplication *app = NSRunningApplication.currentApplication;
        CHECK(app == NSRunningApplication.currentApplication && app.processIdentifier == getpid() &&
              !app.terminated);
        CHECK(
            [app isEqual:[NSRunningApplication runningApplicationWithProcessIdentifier:getpid()]]);
        if (argc > 1) {
            NSArray *screens = NSScreen.screens;
            NSScreen *s = NSScreen.mainScreen;
            CHECK(s && [screens containsObject:s] && !NSIsEmptyRect(s.frame));
            CHECK(s.backingScaleFactor > 0 &&
                  [s.deviceDescription[@"NSScreenNumber"] unsignedIntValue] > 0);
            for (NSScreen *screen in screens) {
                CGDirectDisplayID display=[screen.deviceDescription[@"NSScreenNumber"] unsignedIntValue];
                CGDisplayModeRef mode=CGDisplayCopyDisplayMode(display);
                CHECK(mode);
                double refresh=CGDisplayModeGetRefreshRate(mode);
                NSInteger nominal=refresh>0 ? (NSInteger)(refresh+.5) : 0;
                CHECK(screen.maximumFramesPerSecond==nominal);
                CGDisplayModeRelease(mode);
            }
            printf("screens=%lu logical=%.0fx%.0f scale=%.1f\n", (unsigned long)screens.count,
                   s.frame.size.width, s.frame.size.height, s.backingScaleFactor);
        }
    }
    puts("desktop:process identity and sound category");
    return 0;
}
