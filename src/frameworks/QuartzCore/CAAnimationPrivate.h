/* SPDX-License-Identifier: MIT */
#pragma once
#import <QuartzCore/QuartzCore.h>
#import <Foundation/Foundation.h>
#import <CoreText/CoreText.h>
@interface CALayer (MineAnimationPrivate)
- (void)mineInvalidateHost;
- (void)mineInvalidateComposite;
- (id)mineRasterRepresentationForImage:(CGImageRef)image;
- (void)mineCacheRasterRepresentation:(id)value image:(CGImageRef)image;
- (CGImageRef)mineCopyRasterizedImage:(CGRect *)bounds;
- (CGRect)mineRasterLocalBounds;
- (uint64_t)mineRasterGeneration;
- (BOOL)mineRasterMayCache;
- (id)mineGPURasterRepresentation;
- (void)mineCacheGPURasterRepresentation:(id)value generation:(uint64_t)generation;
- (void)mineDisplayTreeForGPU:(BOOL (^)(CALayer *))nativeDrawing;
- (void)mineSetHost:(id)view;
- (id)mineHost;
- (BOOL)mineIsComposited;
- (void)mineDisplayTree;
- (void)mineRenderSublayersInContext:(CGContextRef)context;
- (void)mineAnimationTick:(NSTimer *)timer;
- (BOOL)mineNeedsDisplayClock;
- (void)mineEnsureClock;
- (CALayer *)minePresentationAtTime:(CFTimeInterval)time;
- (CFTimeInterval)mineNextFrameTime:(CFTimeInterval)time;
- (void)mineApplyAnimation:(CAAnimation *)animation atTime:(double)time base:(CALayer *)base;
- (id)mineAnimationValueForKeyPath:(NSString *)key;
- (void)mineSetAnimationValue:(id)value forKeyPath:(NSString *)key;
@end
FOUNDATION_EXPORT double mineCATimingFraction(CAAnimation *animation,double time,BOOL *visible,BOOL *done);
FOUNDATION_EXPORT id mineCAInterpolate(id from,id to,double fraction);
FOUNDATION_EXPORT NSData *mineCAKeyframePathData(CGPathRef path);
FOUNDATION_EXPORT CGPoint mineCAKeyframePathSample(NSData *data,double fraction,NSArray *keyTimes,BOOL paced,BOOL discrete,double *angle);
FOUNDATION_EXPORT NSUInteger mineCAKeyframePathSegmentCount(NSData *data);
FOUNDATION_EXPORT BOOL mineCALayerHasMonochromeFilter(CALayer *layer);
FOUNDATION_EXPORT void mineCAApplyLayerFilters(CALayer *layer, CGContextRef context);
FOUNDATION_EXPORT CGImageRef mineCACopyLayerRaster(CALayer *layer, CGFloat scale);
FOUNDATION_EXPORT CGImageRef mineCACopyRasterizedLayer(CALayer *layer, CGRect *bounds);
FOUNDATION_EXPORT CGAffineTransform mineCAReplicatorStep(CAReplicatorLayer *layer, CGPoint center);
/* Capture work in the calling thread's current transaction. With no explicit
 * transaction it is committed by the main run loop, or by CATransaction flush. */
FOUNDATION_EXPORT void mineCAAddTransactionCommitAction(void (^action)(void));

@interface CAEmitterLayer (MineParticleDrawing)
- (void)mineEnumerateParticles:(void (^)(CGImageRef, CGPoint, CGSize, CGFloat angle, CGFloat opacity))draw;
@end

#ifdef __cplusplus
extern "C" {
#endif
void mineCAEnumerateTransformPlanes(CATransformLayer *, CGPoint origin, void (^draw)(CALayer *, const double *, CGFloat));
void mineCAEnumerateTextLayer(CATextLayer *,void (^draw)(CTLineRef,CGPoint));
#ifdef __cplusplus
}
#endif
