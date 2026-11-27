/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSView.h>
#import <AppKit/NSOpenGL.h>
@interface NSOpenGLView : NSView
- (instancetype)initWithFrame:(NSRect)frame pixelFormat:(NSOpenGLPixelFormat *)format;
+ (NSOpenGLPixelFormat *)defaultPixelFormat;
@property(nonatomic,retain) NSOpenGLPixelFormat *pixelFormat;
@property(nonatomic,retain) NSOpenGLContext *openGLContext;
@property(nonatomic) BOOL wantsBestResolutionOpenGLSurface;
- (void)clearGLContext;
- (void)prepareOpenGL;
- (void)reshape;
- (void)update;
@end
