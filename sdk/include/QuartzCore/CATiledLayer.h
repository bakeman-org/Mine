/* SPDX-License-Identifier: MIT */
#pragma once
#import <QuartzCore/CALayer.h>
@interface CATiledLayer : CALayer
@property(nonatomic) size_t levelsOfDetail,levelsOfDetailBias;
@property(nonatomic) CGSize tileSize;
+ (CFTimeInterval)fadeDuration;
@end
