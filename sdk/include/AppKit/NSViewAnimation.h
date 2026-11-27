/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSAnimation.h>
#import <AppKit/NSAppKitConstants.h>
@interface NSViewAnimation : NSAnimation
- (instancetype)initWithViewAnimations:(NSArray<NSDictionary *> *)animations;
@property(nonatomic,copy) NSArray<NSDictionary *> *viewAnimations;
@end
