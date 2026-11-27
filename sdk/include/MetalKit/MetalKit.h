/* SPDX-License-Identifier: MIT -- actual view/drawable subset, no alternative renderer. */
#pragma once
#import <AppKit/AppKit.h>
#import <Metal/Metal.h>
#import <QuartzCore/CAMetalLayer.h>
#import <MetalKit/MTKTextureLoader.h>
@class MTKView;
@protocol MTKViewDelegate <NSObject>
- (void)mtkView:(MTKView *)view drawableSizeWillChange:(CGSize)size;
- (void)drawInMTKView:(MTKView *)view;
@end
@interface MTKView : NSView {
 id<MTLDevice> _mtkDevice;
 __weak id<MTKViewDelegate> _mtkDelegate;
 id<CAMetalDrawable> _mtkCurrentDrawable;
 MTLRenderPassDescriptor *_mtkRenderPass;
 MTLClearColor _mtkClearColor;
 double _mtkClearDepth;
 uint32_t _mtkClearStencil;
 NSUInteger _mtkColorPixelFormat,_mtkDepthStencilPixelFormat,_mtkSampleCount;
 NSInteger _mtkPreferredFPS;
 BOOL _mtkPaused,_mtkEnableSetNeedsDisplay,_mtkAutoResizeDrawable,_mtkDrawing,_mtkLayerPresentationInvalidation;
 NSTimer *_mtkTimer;
}
- (instancetype)initWithFrame:(NSRect)frame device:(id<MTLDevice>)device;
@property(retain) id<MTLDevice> device;
@property(weak) id<MTKViewDelegate> delegate;
@property(getter=isPaused) BOOL paused;
@property BOOL enableSetNeedsDisplay,autoResizeDrawable,framebufferOnly;
@property NSInteger preferredFramesPerSecond;
@property CGSize drawableSize;
@property NSUInteger colorPixelFormat,depthStencilPixelFormat,sampleCount;
@property MTLClearColor clearColor;
@property double clearDepth;
@property uint32_t clearStencil;
@property(readonly) id<CAMetalDrawable> currentDrawable;
@property(readonly) MTLRenderPassDescriptor *currentRenderPassDescriptor;
@property(readonly) MTLTexture *depthStencilTexture,*multisampleColorTexture;
- (CALayer *)makeBackingLayer;
- (void)draw;
- (void)releaseDrawables;
@end
