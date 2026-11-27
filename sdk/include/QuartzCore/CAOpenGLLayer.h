/* SPDX-License-Identifier: MIT */
#pragma once
#import <QuartzCore/CALayer.h>
#import <CoreVideo/CoreVideo.h>
#import <OpenGL/OpenGL.h>

@interface CAOpenGLLayer : CALayer
@property(nonatomic, getter=isAsynchronous) BOOL asynchronous;
@property(nonatomic) CGColorSpaceRef colorspace;
@property(nonatomic) BOOL wantsExtendedDynamicRangeContent;
- (CGLPixelFormatObj)copyCGLPixelFormatForDisplayMask:(uint32_t)mask;
- (void)releaseCGLPixelFormat:(CGLPixelFormatObj)pixelFormat;
- (CGLContextObj)copyCGLContextForPixelFormat:(CGLPixelFormatObj)pixelFormat;
- (void)releaseCGLContext:(CGLContextObj)context;
- (BOOL)canDrawInCGLContext:(CGLContextObj)context pixelFormat:(CGLPixelFormatObj)pixelFormat
              forLayerTime:(CFTimeInterval)time displayTime:(const CVTimeStamp *)timestamp;
- (void)drawInCGLContext:(CGLContextObj)context pixelFormat:(CGLPixelFormatObj)pixelFormat
           forLayerTime:(CFTimeInterval)time displayTime:(const CVTimeStamp *)timestamp;
@end
