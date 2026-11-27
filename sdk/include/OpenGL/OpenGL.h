/* SPDX-License-Identifier: MIT -- Mine CGL context and bitmap drawable subset. */
#pragma once
#include "gl.h"
#include "../IOSurface/IOSurfaceRef.h"
typedef struct _CGLContextObject *CGLContextObj;
typedef struct _CGLPixelFormatObject *CGLPixelFormatObj;
typedef struct _CGLRendererInfoObject *CGLRendererInfoObj;
typedef struct _CGLShareGroupRec *CGLShareGroupObj;
typedef enum {
    kCGLNoError=0, kCGLBadAttribute=10000, kCGLBadProperty=10001,
    kCGLBadPixelFormat=10002, kCGLBadRendererInfo=10003, kCGLBadContext=10004,
    kCGLBadDrawable=10005, kCGLBadDisplay=10006, kCGLBadState=10007,
    kCGLBadValue=10008, kCGLBadMatch=10009, kCGLBadEnumeration=10010,
    kCGLBadOffScreen=10011, kCGLBadFullScreen=10012, kCGLBadWindow=10013,
    kCGLBadAddress=10014, kCGLBadCodeModule=10015, kCGLBadAlloc=10016,
    kCGLBadConnection=10017
} CGLError;
typedef enum {
    kCGLPFADoubleBuffer=5, kCGLPFAColorSize=8, kCGLPFAAlphaSize=11, kCGLPFADepthSize=12,
    kCGLPFAStencilSize=13, kCGLPFAMinimumPolicy=51, kCGLPFAOffScreen=53, kCGLPFANoRecovery=72,
    kCGLPFAAccelerated=73, kCGLPFAWindow=80, kCGLPFAAllowOfflineRenderers=96,
    kCGLPFAOpenGLProfile=99, kCGLPFASupportsAutomaticGraphicsSwitching=101
} CGLPixelFormatAttribute;
typedef enum { kCGLCPSwapInterval=222, kCGLCPSurfaceOpacity=236 } CGLContextParameter;
typedef enum { kCGLCESwapRectangle=201,kCGLCESwapLimit=203,kCGLCERasterization=221,kCGLCEStateValidation=301,
    kCGLCESurfaceBackingSize=305,kCGLCEDisplayListOptimization=307,kCGLCEMPEngine=313,kCGLCECrashOnRemovedFunctions=316 } CGLContextEnable;
typedef enum {
    kCGLRPOffScreen=53, kCGLRPRendererID=70, kCGLRPAccelerated=73,
    kCGLRPVideoMemory=78, kCGLRPTextureMemory=79, kCGLRPDisplayMask=84,
    kCGLRPRendererCount=128, kCGLRPOnline=133,
    kCGLRPVideoMemoryMegabytes=131, kCGLRPTextureMemoryMegabytes=132
} CGLRendererProperty;
enum { kCGLOGLPVersion_Legacy=0x1000, kCGLOGLPVersion_3_2_Core=0x3200,
       kCGLOGLPVersion_4_1_Core=0x4100 };
#ifdef __cplusplus
extern "C" {
#endif
CGLError CGLChoosePixelFormat(const CGLPixelFormatAttribute *attributes,CGLPixelFormatObj *format,GLint *count);
CGLError CGLDescribePixelFormat(CGLPixelFormatObj format,GLint screen,CGLPixelFormatAttribute attribute,GLint *value);
CGLPixelFormatObj CGLRetainPixelFormat(CGLPixelFormatObj format);
void CGLReleasePixelFormat(CGLPixelFormatObj format);
CGLError CGLDestroyPixelFormat(CGLPixelFormatObj format);
CGLError CGLCreateContext(CGLPixelFormatObj format,CGLContextObj share,CGLContextObj *context);
CGLContextObj CGLRetainContext(CGLContextObj context);
GLuint CGLGetContextRetainCount(CGLContextObj context);
void CGLReleaseContext(CGLContextObj context);
CGLError CGLDestroyContext(CGLContextObj context);
CGLError CGLSetCurrentContext(CGLContextObj context);
CGLContextObj CGLGetCurrentContext(void);
CGLPixelFormatObj CGLGetPixelFormat(CGLContextObj context);
CGLError CGLLockContext(CGLContextObj context);
CGLError CGLUnlockContext(CGLContextObj context);
CGLError CGLFlushDrawable(CGLContextObj context);
CGLError CGLSetParameter(CGLContextObj context,CGLContextParameter parameter,const GLint *values);
CGLError CGLEnable(CGLContextObj context,CGLContextEnable capability);
CGLError CGLDisable(CGLContextObj context,CGLContextEnable capability);
CGLError CGLIsEnabled(CGLContextObj context,CGLContextEnable capability,GLint *enabled);
CGLError CGLGetParameter(CGLContextObj context,CGLContextParameter parameter,GLint *values);
CGLError CGLTexImageIOSurface2D(CGLContextObj context,GLenum target,GLenum internalFormat,
                              GLsizei width,GLsizei height,GLenum format,GLenum type,
                              IOSurfaceRef surface,GLuint plane);
CGLError CGLQueryRendererInfo(GLuint displayMask,CGLRendererInfoObj *rend,GLint *nRend);
CGLError CGLDestroyRendererInfo(CGLRendererInfoObj rend);
CGLError CGLDescribeRenderer(CGLRendererInfoObj rend,GLint rendNum,CGLRendererProperty prop,GLint *value);
CGLShareGroupObj CGLGetShareGroup(CGLContextObj context);
CGLError CGLGetVirtualScreen(CGLContextObj context,GLint *screen);
CGLError CGLSetVirtualScreen(CGLContextObj context,GLint screen);
void *CGLGetProcAddress(const char *name);
const char *CGLErrorString(CGLError error);
#ifdef __cplusplus
}
#endif
