/* SPDX-License-Identifier: MIT -- public drawable frontend over Mine Metal/IOSurface. */
#pragma once
#import <QuartzCore/QuartzCore.h>
#import <Metal/Metal.h>
#import <QuartzCore/CAEDRMetadata.h>
@class CAMetalLayer;
@protocol CAMetalDrawable <MTLDrawable>
@property(nonatomic,readonly) MTLTexture *texture;
@property(nonatomic,readonly) CAMetalLayer *layer;
@end
@interface CAMetalLayer : CALayer {
 id<MTLDevice> _metalDevice;
 CGColorSpaceRef _metalColorspace;
 NSUInteger _metalPixelFormat,_maximumDrawableCount,_activeDrawables,_nextDrawableID;
 CGSize _metalDrawableSize;
 BOOL _explicitDrawableSize,_framebufferOnly,_allowsNextDrawableTimeout,_displaySyncEnabled,_presentsWithTransaction;
 BOOL _wantsExtendedDynamicRangeContent;
 CAEDRMetadata *_edrMetadata;
 void *_drawableSynchronization;
 /* Retired textures whose GPU producer completed, kept for slot reuse at the
  * same extent/format. Reuse is what lets the compositor keep one external
  * image import per slot instead of one per submitted frame. Drawable objects
  * themselves are not pooled, so their public lifetimes end with the frame. */
 id _retiredTextures;
 CGSize _retiredDrawableSize;
 NSUInteger _retiredDrawableFormat;
}
@property(retain) id<MTLDevice> device;
@property CGColorSpaceRef colorspace;
@property NSUInteger pixelFormat,maximumDrawableCount;
@property CGSize drawableSize;
@property BOOL framebufferOnly,allowsNextDrawableTimeout,displaySyncEnabled,presentsWithTransaction;
@property BOOL wantsExtendedDynamicRangeContent;
@property(copy) CAEDRMetadata *EDRMetadata;
- (id<CAMetalDrawable>)nextDrawable;
@end
