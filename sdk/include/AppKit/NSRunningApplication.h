/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>
#include <sys/types.h>
@interface NSRunningApplication : NSObject
+ (NSRunningApplication *)currentApplication;
+ (NSRunningApplication *)runningApplicationWithProcessIdentifier:(pid_t)pid;
+ (NSArray<NSRunningApplication *> *)runningApplicationsWithBundleIdentifier:(NSString *)identifier;
@property(readonly) pid_t processIdentifier;
@property(readonly, copy) NSString *bundleIdentifier, *localizedName;
@property(readonly, copy) NSURL *bundleURL, *executableURL;
@property(readonly, getter=isTerminated) BOOL terminated;
@property(readonly, getter=isActive) BOOL active;
typedef NS_OPTIONS(NSUInteger, NSApplicationActivationOptions) {
    NSApplicationActivateIgnoringOtherApps = 1 << 0,
    NSApplicationActivateAllWindows = 1 << 2,
    NSApplicationActivateNoWindows = 1 << 3,
};
- (BOOL)activateWithOptions:(NSApplicationActivationOptions)options;
@end
