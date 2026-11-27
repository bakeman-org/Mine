/* SPDX-License-Identifier: MIT */
#pragma once
#include <Foundation/NSGeometry.h>
#include <stdbool.h>
typedef struct CGAffineTransform { CGFloat a,b,c,d,tx,ty; } CGAffineTransform;
#ifdef __cplusplus
extern "C" {
#endif
extern const CGAffineTransform CGAffineTransformIdentity;
CGAffineTransform CGAffineTransformScale(CGAffineTransform,CGFloat,CGFloat);
CGAffineTransform CGAffineTransformMake(CGFloat,CGFloat,CGFloat,CGFloat,CGFloat,CGFloat);
CGAffineTransform CGAffineTransformMakeTranslation(CGFloat,CGFloat);
CGAffineTransform CGAffineTransformMakeScale(CGFloat,CGFloat);
CGAffineTransform CGAffineTransformMakeRotation(CGFloat);
CGAffineTransform CGAffineTransformTranslate(CGAffineTransform,CGFloat,CGFloat);
CGAffineTransform CGAffineTransformRotate(CGAffineTransform,CGFloat);
CGAffineTransform CGAffineTransformConcat(CGAffineTransform,CGAffineTransform);
CGAffineTransform CGAffineTransformInvert(CGAffineTransform);
bool CGAffineTransformIsIdentity(CGAffineTransform);
bool CGAffineTransformEqualToTransform(CGAffineTransform,CGAffineTransform);
CGPoint CGPointApplyAffineTransform(CGPoint,CGAffineTransform);
CGSize CGSizeApplyAffineTransform(CGSize,CGAffineTransform);
CGRect CGRectApplyAffineTransform(CGRect,CGAffineTransform);
#ifdef __cplusplus
}
#endif
