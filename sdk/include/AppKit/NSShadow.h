/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSColor.h>
FOUNDATION_EXPORT NSString *const NSShadowAttributeName;
@interface NSShadow : NSObject <NSCopying>
@property(nonatomic, copy) NSColor *shadowColor;
@property(nonatomic) NSSize shadowOffset;
@property(nonatomic) CGFloat shadowBlurRadius;
- (void)set;
@end
