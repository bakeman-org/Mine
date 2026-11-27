/* SPDX-License-Identifier: MIT */
#pragma once
#import <QuartzCore/CALayer.h>
FOUNDATION_EXPORT NSString *const kCAGradientLayerAxial,*const kCAGradientLayerRadial,*const kCAGradientLayerConic;
@interface CAGradientLayer : CALayer
@property(nonatomic,copy) NSArray *colors,*locations;
@property(nonatomic) CGPoint startPoint,endPoint;
@property(nonatomic,copy) NSString *type;
@end
