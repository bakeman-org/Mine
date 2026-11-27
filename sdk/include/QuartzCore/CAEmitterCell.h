/* SPDX-License-Identifier: MIT */
#pragma once
#import <QuartzCore/CAMediaTiming.h>
#import <CoreGraphics/CoreGraphics.h>
@interface CAEmitterCell : NSObject <NSCopying, NSSecureCoding, CAMediaTiming>
+ (instancetype)emitterCell;
@property(nonatomic,copy) NSString *name;
@property(nonatomic,getter=isEnabled) BOOL enabled;
@property(nonatomic) float birthRate, lifetime, lifetimeRange;
@property(nonatomic) CGFloat emissionLatitude, emissionLongitude, emissionRange;
@property(nonatomic) CGFloat velocity, velocityRange, xAcceleration, yAcceleration, zAcceleration;
@property(nonatomic) CGFloat scale, scaleRange, scaleSpeed, spin, spinRange;
@property(nonatomic) CGColorRef color;
@property(nonatomic) float redRange, greenRange, blueRange, alphaRange;
@property(nonatomic) float redSpeed, greenSpeed, blueSpeed, alphaSpeed;
@property(nonatomic,retain) id contents;
@property(nonatomic) CGRect contentsRect;
@property(nonatomic) CGFloat contentsScale;
@property(nonatomic,copy) NSString *minificationFilter, *magnificationFilter;
@property(nonatomic) float minificationFilterBias;
@property(nonatomic,copy) NSArray<CAEmitterCell *> *emitterCells;
@property(nonatomic,copy) NSDictionary *style;
@property(nonatomic) CFTimeInterval beginTime, duration, timeOffset, repeatDuration;
@property(nonatomic) float speed, repeatCount;
@property(nonatomic) BOOL autoreverses;
@property(nonatomic,copy) CAMediaTimingFillMode fillMode;
@end
