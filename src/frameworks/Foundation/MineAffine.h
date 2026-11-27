/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSAffineTransform.h>
static inline NSAffineTransformStruct mineIdentity(void) {
    return (NSAffineTransformStruct){1, 0, 0, 1, 0, 0};
}
// Composition applies the right-hand matrix to a point first.
static inline NSAffineTransformStruct mineCompose(NSAffineTransformStruct a,
                                                  NSAffineTransformStruct b) {
    return (NSAffineTransformStruct){
        a.m11 * b.m11 + a.m21 * b.m12,      a.m12 * b.m11 + a.m22 * b.m12,
        a.m11 * b.m21 + a.m21 * b.m22,      a.m12 * b.m21 + a.m22 * b.m22,
        a.m11 * b.tX + a.m21 * b.tY + a.tX, a.m12 * b.tX + a.m22 * b.tY + a.tY};
}
static inline NSPoint mineTransformPoint(NSAffineTransformStruct t, NSPoint p) {
    return NSMakePoint(t.m11 * p.x + t.m21 * p.y + t.tX, t.m12 * p.x + t.m22 * p.y + t.tY);
}
