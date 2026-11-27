/* SPDX-License-Identifier: MIT */
#pragma once
#import <objc/NSObject.h>
@class NSString;
@interface SBObject : NSObject
@end
@interface SBApplication : SBObject
+ (instancetype)applicationWithBundleIdentifier:(NSString *)identifier;
- (instancetype)initWithBundleIdentifier:(NSString *)identifier;
@property(readonly, getter=isRunning) BOOL running;
@end
