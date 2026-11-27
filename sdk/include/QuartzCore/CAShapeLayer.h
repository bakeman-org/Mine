/* SPDX-License-Identifier: MIT */
#pragma once
#import <QuartzCore/CALayer.h>
FOUNDATION_EXPORT NSString *const kCAFillRuleNonZero,*const kCAFillRuleEvenOdd;
FOUNDATION_EXPORT NSString *const kCALineCapButt,*const kCALineCapRound,*const kCALineCapSquare;
FOUNDATION_EXPORT NSString *const kCALineJoinMiter,*const kCALineJoinRound,*const kCALineJoinBevel;
@interface CAShapeLayer : CALayer
@property(nonatomic) CGPathRef path;
@property(nonatomic) CGColorRef fillColor,strokeColor;
@property(nonatomic,copy) NSString *fillRule,*lineCap,*lineJoin;
@property(nonatomic) CGFloat lineWidth,miterLimit,strokeStart,strokeEnd,lineDashPhase;
@property(nonatomic,copy) NSArray *lineDashPattern;
@end
