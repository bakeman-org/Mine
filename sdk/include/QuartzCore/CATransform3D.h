/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreGraphics/CGAffineTransform.h>
#include <stdbool.h>
typedef struct CATransform3D {
 CGFloat m11,m12,m13,m14,m21,m22,m23,m24,m31,m32,m33,m34,m41,m42,m43,m44;
} CATransform3D;
#ifdef __cplusplus
extern "C" {
#endif
extern const CATransform3D CATransform3DIdentity;
bool CATransform3DIsIdentity(CATransform3D);
bool CATransform3DEqualToTransform(CATransform3D,CATransform3D);
CATransform3D CATransform3DMakeTranslation(CGFloat,CGFloat,CGFloat);
CATransform3D CATransform3DMakeScale(CGFloat,CGFloat,CGFloat);
CATransform3D CATransform3DMakeRotation(CGFloat,CGFloat,CGFloat,CGFloat);
CATransform3D CATransform3DTranslate(CATransform3D,CGFloat,CGFloat,CGFloat);
CATransform3D CATransform3DScale(CATransform3D,CGFloat,CGFloat,CGFloat);
CATransform3D CATransform3DRotate(CATransform3D,CGFloat,CGFloat,CGFloat,CGFloat);
CATransform3D CATransform3DConcat(CATransform3D,CATransform3D);
CATransform3D CATransform3DInvert(CATransform3D);
CATransform3D CATransform3DMakeAffineTransform(CGAffineTransform);
bool CATransform3DIsAffine(CATransform3D);
CGAffineTransform CATransform3DGetAffineTransform(CATransform3D);
#ifdef __cplusplus
}
#endif
#ifdef __OBJC__
#import <Foundation/NSValue.h>
@interface NSValue (CATransform3D)
+ (NSValue *)valueWithCATransform3D:(CATransform3D)t;
- (CATransform3D)CATransform3DValue;
@end
#endif
