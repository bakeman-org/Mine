/* SPDX-License-Identifier: MIT */
#pragma once
#import <QuartzCore/CALayer.h>
#import <QuartzCore/CAEmitterCell.h>
typedef NSString *CAEmitterLayerEmitterShape, *CAEmitterLayerEmitterMode, *CAEmitterLayerRenderMode;
FOUNDATION_EXPORT CAEmitterLayerEmitterShape const kCAEmitterLayerPoint, kCAEmitterLayerLine, kCAEmitterLayerRectangle,
    kCAEmitterLayerCuboid, kCAEmitterLayerCircle, kCAEmitterLayerSphere;
FOUNDATION_EXPORT CAEmitterLayerEmitterMode const kCAEmitterLayerPoints, kCAEmitterLayerOutline, kCAEmitterLayerSurface, kCAEmitterLayerVolume;
FOUNDATION_EXPORT CAEmitterLayerRenderMode const kCAEmitterLayerUnordered, kCAEmitterLayerOldestFirst, kCAEmitterLayerOldestLast,
    kCAEmitterLayerBackToFront, kCAEmitterLayerAdditive;
@interface CAEmitterLayer : CALayer
@property(nonatomic,copy) NSArray<CAEmitterCell *> *emitterCells;
@property(nonatomic) float birthRate, lifetime, velocity, scale, spin;
@property(nonatomic) CGPoint emitterPosition;
@property(nonatomic) CGFloat emitterZPosition, emitterDepth;
@property(nonatomic) CGSize emitterSize;
@property(nonatomic,copy) CAEmitterLayerEmitterShape emitterShape;
@property(nonatomic,copy) CAEmitterLayerEmitterMode emitterMode;
@property(nonatomic,copy) CAEmitterLayerRenderMode renderMode;
@property(nonatomic) BOOL preservesDepth;
@property(nonatomic) uint32_t seed;
@end
