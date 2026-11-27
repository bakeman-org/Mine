/* SPDX-License-Identifier: MIT -- Mine legacy OpenGL interface. */
#pragma once

#include <OpenGL/gl.h>

typedef struct MineAGLContext *AGLContext;
typedef struct MineAGLPixelFormat *AGLPixelFormat;
typedef struct MineAGLDrawable *AGLDrawable;
typedef struct MineAGLDevice **AGLDevice;

enum {
    AGL_NONE=0, AGL_RGBA=4, AGL_DOUBLEBUFFER=5,
    AGL_RED_SIZE=8, AGL_GREEN_SIZE=9, AGL_BLUE_SIZE=10, AGL_ALPHA_SIZE=11,
    AGL_DEPTH_SIZE=12, AGL_STENCIL_SIZE=13, AGL_PIXEL_SIZE=50,
    AGL_OFFSCREEN=53, AGL_FULLSCREEN=54, AGL_NO_RECOVERY=72, AGL_ACCELERATED=73,
    AGL_WINDOW=80, AGL_BUFFER_RECT=202, AGL_SWAP_INTERVAL=222, AGL_BUFFER_NAME=231,
    AGL_SURFACE_OPACITY=236
};
enum {
    AGL_NO_ERROR=0, AGL_BAD_ATTRIBUTE=10000, AGL_BAD_PROPERTY=10001,
    AGL_BAD_PIXELFMT=10002, AGL_BAD_RENDINFO=10003, AGL_BAD_CONTEXT=10004,
    AGL_BAD_DRAWABLE=10005, AGL_BAD_GDEV=10006, AGL_BAD_STATE=10007,
    AGL_BAD_VALUE=10008, AGL_BAD_MATCH=10009, AGL_BAD_ENUM=10010,
    AGL_BAD_OFFSCREEN=10011, AGL_BAD_FULLSCREEN=10012, AGL_BAD_WINDOW=10013,
    AGL_BAD_POINTER=10014, AGL_BAD_MODULE=10015, AGL_BAD_ALLOC=10016,
    AGL_BAD_CONNECTION=10017, AGL_INVALID_FUNCTION=10018
};

#ifdef __cplusplus
extern "C" {
#endif
AGLPixelFormat aglChoosePixelFormat(const void *devices, GLint deviceCount, const GLint *attributes);
AGLPixelFormat aglCreatePixelFormat(const GLint *attributes);
GLboolean aglDescribePixelFormat(AGLPixelFormat format, GLint attribute, GLint *value);
AGLPixelFormat aglNextPixelFormat(AGLPixelFormat format);
void aglDestroyPixelFormat(AGLPixelFormat format);
GLboolean aglGetCGLPixelFormat(AGLPixelFormat format, void **value);

AGLContext aglCreateContext(AGLPixelFormat format, AGLContext share);
GLboolean aglDestroyContext(AGLContext context);
GLboolean aglGetCGLContext(AGLContext context, void **value);
GLboolean aglSetCurrentContext(AGLContext context);
AGLContext aglGetCurrentContext(void);

GLboolean aglSetDrawable(AGLContext context, AGLDrawable drawable);
AGLDrawable aglGetDrawable(AGLContext context);
GLboolean aglSetFullScreen(AGLContext context, GLsizei width, GLsizei height, GLsizei frequency, GLint device);
GLboolean aglUpdateContext(AGLContext context);
void aglSwapBuffers(AGLContext context);
GLboolean aglSetInteger(AGLContext context, GLenum parameter, const GLint *values);
GLboolean aglGetInteger(AGLContext context, GLenum parameter, GLint *values);

GLenum aglGetError(void);
const GLubyte *aglErrorString(GLenum error);
#ifdef __cplusplus
}
#endif
