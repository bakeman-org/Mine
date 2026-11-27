/* SPDX-License-Identifier: MIT -- independently declared public AppKit ABI. */
#pragma once
#import <AppKit/NSViewController.h>
#import <AppKit/NSLayoutConstraint.h>
@interface NSTitlebarAccessoryViewController : NSViewController
@property(nonatomic) NSLayoutAttribute layoutAttribute;
@property(nonatomic) CGFloat fullScreenMinHeight;
@property(nonatomic,getter=isHidden) BOOL hidden;
- (void)removeFromParentViewController;
@end
