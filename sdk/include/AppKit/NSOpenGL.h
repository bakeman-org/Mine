/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>
#include <OpenGL/OpenGL.h>
typedef uint32_t NSOpenGLPixelFormatAttribute;
typedef GLint NSOpenGLContextParameter;
enum {
    NSOpenGLPFADoubleBuffer=kCGLPFADoubleBuffer,NSOpenGLPFAColorSize=kCGLPFAColorSize,
    NSOpenGLPFAAlphaSize=kCGLPFAAlphaSize,NSOpenGLPFADepthSize=kCGLPFADepthSize,
    NSOpenGLPFAStencilSize=kCGLPFAStencilSize,NSOpenGLPFAOffScreen=kCGLPFAOffScreen,
    NSOpenGLPFANoRecovery=kCGLPFANoRecovery,NSOpenGLPFAAccelerated=kCGLPFAAccelerated,
    NSOpenGLPFAMinimumPolicy=kCGLPFAMinimumPolicy,
    NSOpenGLPFAWindow=kCGLPFAWindow,NSOpenGLPFAAllowOfflineRenderers=kCGLPFAAllowOfflineRenderers,
    NSOpenGLPFAOpenGLProfile=kCGLPFAOpenGLProfile,
    NSOpenGLProfileVersionLegacy=kCGLOGLPVersion_Legacy,
    NSOpenGLProfileVersion3_2Core=kCGLOGLPVersion_3_2_Core,
    NSOpenGLProfileVersion4_1Core=kCGLOGLPVersion_4_1_Core,
    NSOpenGLCPSwapInterval=kCGLCPSwapInterval,NSOpenGLCPSurfaceOpacity=kCGLCPSurfaceOpacity
};
@class NSView;
@interface NSOpenGLPixelFormat : NSObject
- (instancetype)initWithAttributes:(const NSOpenGLPixelFormatAttribute *)attributes;
- (instancetype)initWithCGLPixelFormatObj:(CGLPixelFormatObj)format;
- (CGLPixelFormatObj)CGLPixelFormatObj;
@property(readonly) GLint numberOfVirtualScreens;
- (void)getValues:(GLint *)values forAttribute:(NSOpenGLPixelFormatAttribute)attribute forVirtualScreen:(GLint)screen;
@end
@interface NSOpenGLContext : NSObject
- (instancetype)initWithFormat:(NSOpenGLPixelFormat *)format shareContext:(NSOpenGLContext *)share;
- (instancetype)initWithCGLContextObj:(CGLContextObj)context;
- (CGLContextObj)CGLContextObj;
@property(readonly) NSOpenGLPixelFormat *pixelFormat;
+ (NSOpenGLContext *)currentContext;
+ (void)clearCurrentContext;
- (void)makeCurrentContext;
@property(nonatomic,assign) NSView *view;
- (void)clearDrawable;
- (void)update;
- (void)flushBuffer;
- (void)setValues:(const GLint *)values forParameter:(NSOpenGLContextParameter)parameter;
- (void)getValues:(GLint *)values forParameter:(NSOpenGLContextParameter)parameter;
@end
