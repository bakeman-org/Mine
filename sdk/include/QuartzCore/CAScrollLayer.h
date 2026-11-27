/* SPDX-License-Identifier: MIT */
#pragma once
#import <QuartzCore/CALayer.h>
FOUNDATION_EXPORT NSString *const kCAScrollNone,*const kCAScrollVertically,*const kCAScrollHorizontally,*const kCAScrollBoth;
@interface CAScrollLayer : CALayer
@property(nonatomic,copy) NSString *scrollMode;
- (void)scrollToPoint:(CGPoint)point;
- (void)scrollToRect:(CGRect)rect;
@end
