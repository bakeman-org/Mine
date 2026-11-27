/* SPDX-License-Identifier: MIT */
#import "FoundationPrivate.h"
#import "MineAffine.h"
#include <math.h>
@implementation NSAffineTransform
+ (NSAffineTransform *)transform {
    return [[[self alloc] init] autorelease];
}
- (instancetype)init {
    if ((self = [super init]))
        _transformStruct = mineIdentity();
    return self;
}
- (instancetype)initWithTransform:(NSAffineTransform *)t {
    if ((self = [super init]))
        _transformStruct = t ? t.transformStruct : mineIdentity();
    return self;
}
- (void)translateXBy:(CGFloat)x yBy:(CGFloat)y {
    _transformStruct = mineCompose(_transformStruct, (NSAffineTransformStruct){1, 0, 0, 1, x, y});
}
- (void)scaleBy:(CGFloat)s {
    [self scaleXBy:s yBy:s];
}
- (void)scaleXBy:(CGFloat)x yBy:(CGFloat)y {
    _transformStruct = mineCompose(_transformStruct, (NSAffineTransformStruct){x, 0, 0, y, 0, 0});
}
- (void)rotateByDegrees:(CGFloat)d {
    [self rotateByRadians:d * 0.01745329251994329577];
}
- (void)rotateByRadians:(CGFloat)r {
    CGFloat c = cos(r), s = sin(r);
    _transformStruct = mineCompose(_transformStruct, (NSAffineTransformStruct){c, s, -s, c, 0, 0});
}
- (void)appendTransform:(NSAffineTransform *)t {
    _transformStruct = mineCompose(t.transformStruct, _transformStruct);
}
- (void)prependTransform:(NSAffineTransform *)t {
    _transformStruct = mineCompose(_transformStruct, t.transformStruct);
}
- (void)invert {
    NSAffineTransformStruct t = _transformStruct;
    CGFloat d = t.m11 * t.m22 - t.m12 * t.m21;
    if (!d || !isfinite(d))
        mineRaise(NSInvalidArgumentException, @"Singular affine transform");
    _transformStruct = (NSAffineTransformStruct){t.m22 / d,
                                                 -t.m12 / d,
                                                 -t.m21 / d,
                                                 t.m11 / d,
                                                 (t.m21 * t.tY - t.m22 * t.tX) / d,
                                                 (t.m12 * t.tX - t.m11 * t.tY) / d};
}
- (NSPoint)transformPoint:(NSPoint)p {
    return mineTransformPoint(_transformStruct, p);
}
- (NSSize)transformSize:(NSSize)s {
    NSAffineTransformStruct t = _transformStruct;
    return NSMakeSize(t.m11 * s.width + t.m21 * s.height, t.m12 * s.width + t.m22 * s.height);
}
- (id)copyWithZone:(NSZone *)z {
    return [[[self class] alloc] initWithTransform:self];
}
@end
