/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSGeometry.h>
typedef struct {
    CGFloat m11, m12, m21, m22, tX, tY;
} NSAffineTransformStruct;
@interface NSAffineTransform : NSObject <NSCopying>
+ (NSAffineTransform *)transform;
- (instancetype)initWithTransform:(NSAffineTransform *)transform;
@property NSAffineTransformStruct transformStruct;
- (void)translateXBy:(CGFloat)x yBy:(CGFloat)y;
- (void)scaleBy:(CGFloat)factor;
- (void)scaleXBy:(CGFloat)x yBy:(CGFloat)y;
- (void)rotateByDegrees:(CGFloat)degrees;
- (void)rotateByRadians:(CGFloat)radians;
- (void)appendTransform:(NSAffineTransform *)transform;
- (void)prependTransform:(NSAffineTransform *)transform;
- (void)invert;
- (NSPoint)transformPoint:(NSPoint)point;
- (NSSize)transformSize:(NSSize)size;
@end
