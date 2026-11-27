/* SPDX-License-Identifier: MIT */
#pragma once
#import <QuartzCore/CALayer.h>
@interface CAReplicatorLayer : CALayer
@property(nonatomic) NSInteger instanceCount;
@property(nonatomic) BOOL preservesDepth;
@property(nonatomic) CFTimeInterval instanceDelay;
@property(nonatomic) CATransform3D instanceTransform;
@property(nonatomic) CGColorRef instanceColor;
@property(nonatomic) float instanceRedOffset,instanceGreenOffset,instanceBlueOffset,instanceAlphaOffset;
@end
