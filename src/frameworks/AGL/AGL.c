/* SPDX-License-Identifier: MIT -- legacy AGL adapter using Mine CGL contexts. */
#include <AGL/agl.h>
#include <mine/opengl_abi.h>
#include <stddef.h>

static _Thread_local GLenum pendingError;
static _Thread_local AGLContext currentAGL;

static GLboolean error(GLenum code) {
    if (pendingError == AGL_NO_ERROR) pendingError = code;
    return GL_FALSE;
}

static GLboolean fromCGL(CGLError result) {
    // AGL and CGL assign the same values to the shared errors.
    if (result == kCGLNoError) return GL_TRUE;
    return error(result >= kCGLBadAttribute && result <= kCGLBadConnection ?
                 (GLenum)result : AGL_BAD_STATE);
}

GLenum aglGetError(void) {
    GLenum result = pendingError;
    pendingError = AGL_NO_ERROR;
    return result;
}

const GLubyte *aglErrorString(GLenum code) {
    if (code == AGL_INVALID_FUNCTION) return (const GLubyte *)"Unavailable legacy operation";
    if (code == AGL_NO_ERROR || (code >= AGL_BAD_ATTRIBUTE && code <= AGL_BAD_CONNECTION))
        return (const GLubyte *)CGLErrorString((CGLError)code);
    return (const GLubyte *)"No such error code.";
}

static CGLPixelFormatAttribute formatAttribute(GLint attribute) {
    switch (attribute) {
    case AGL_DOUBLEBUFFER: return kCGLPFADoubleBuffer;
    case AGL_ALPHA_SIZE: return kCGLPFAAlphaSize;
    case AGL_DEPTH_SIZE: return kCGLPFADepthSize;
    case AGL_STENCIL_SIZE: return kCGLPFAStencilSize;
    case AGL_OFFSCREEN: return kCGLPFAOffScreen;
    case AGL_NO_RECOVERY: return kCGLPFANoRecovery;
    case AGL_ACCELERATED: return kCGLPFAAccelerated;
    default: return 0;
    }
}

AGLPixelFormat aglChoosePixelFormat(const void *devices, GLint count, const GLint *attributes) {
    if (devices || count) { error(AGL_BAD_GDEV); return NULL; }
    return aglCreatePixelFormat(attributes);
}

AGLPixelFormat aglCreatePixelFormat(const GLint *attributes) {
    if (!attributes) { error(AGL_BAD_POINTER); return NULL; }
    CGLPixelFormatAttribute translated[64];
    unsigned count = 0;
    GLboolean rgba = GL_FALSE, alphaSpecified = GL_FALSE, terminated = GL_FALSE;
    GLint pixelSize = 0;
    for (unsigned index = 0; index < 64; ++index) {
        GLint attribute = attributes[index];
        if (attribute == AGL_NONE) { terminated = GL_TRUE; break; }
        if (attribute == AGL_RGBA) { rgba = GL_TRUE; continue; }
        CGLPixelFormatAttribute cgl = formatAttribute(attribute);
        switch (attribute) {
        case AGL_RED_SIZE: case AGL_GREEN_SIZE: case AGL_BLUE_SIZE:
            // Mine's CGL format requests at least eight bits of each component.
            if (++index >= 64) { error(AGL_BAD_ATTRIBUTE); return NULL; }
            if (attributes[index] < 0 || attributes[index] > 8) {
                error(AGL_BAD_VALUE); return NULL;
            }
            break;
        case AGL_PIXEL_SIZE:
            if (++index >= 64) { error(AGL_BAD_ATTRIBUTE); return NULL; }
            pixelSize = attributes[index];
            if (pixelSize != 24 && pixelSize != 32) {
                error(AGL_BAD_VALUE); return NULL;
            }
            break;
        case AGL_ALPHA_SIZE: case AGL_DEPTH_SIZE: case AGL_STENCIL_SIZE:
            if (++index >= 64 || count > 61) { error(AGL_BAD_ATTRIBUTE); return NULL; }
            translated[count++] = cgl;
            translated[count++] = (CGLPixelFormatAttribute)attributes[index];
            if (attribute == AGL_ALPHA_SIZE) alphaSpecified = GL_TRUE;
            break;
        default:
            if (!cgl || count >= 63) { error(AGL_BAD_ATTRIBUTE); return NULL; }
            translated[count++] = cgl;
            break;
        }
    }
    if (!terminated) { error(AGL_BAD_ATTRIBUTE); return NULL; }
    if (!rgba) { error(AGL_BAD_PIXELFMT); return NULL; }
    if (pixelSize && !alphaSpecified) {
        if (count > 61) { error(AGL_BAD_ATTRIBUTE); return NULL; }
        translated[count++] = kCGLPFAAlphaSize;
        translated[count++] = (CGLPixelFormatAttribute)(pixelSize - 24);
    }
    translated[count] = 0;
    CGLPixelFormatObj format = NULL;
    GLint screens = 0;
    CGLError status = CGLChoosePixelFormat(translated, &format, &screens);
    if (!fromCGL(status)) return NULL;
    if (!format || screens != 1) {
        CGLReleasePixelFormat(format);
        error(AGL_BAD_PIXELFMT);
        return NULL;
    }
    if (pixelSize) {
        GLint actual;
        if (!aglDescribePixelFormat((AGLPixelFormat)format, AGL_PIXEL_SIZE, &actual) ||
            actual != pixelSize) {
            CGLReleasePixelFormat(format);
            error(AGL_BAD_MATCH);
            return NULL;
        }
    }
    return (AGLPixelFormat)format;
}

GLboolean aglDescribePixelFormat(AGLPixelFormat format, GLint attribute, GLint *value) {
    if (!format) return error(AGL_BAD_PIXELFMT);
    if (!value) return error(AGL_BAD_POINTER);
    CGLPixelFormatObj cgl = (CGLPixelFormatObj)format;
    if (attribute == AGL_RGBA) { *value = 1; return GL_TRUE; }
    if (attribute >= AGL_RED_SIZE && attribute <= AGL_BLUE_SIZE) {
        GLint color;
        if (!fromCGL(CGLDescribePixelFormat(cgl, 0, kCGLPFAColorSize, &color))) return GL_FALSE;
        if (color != 24) return error(AGL_BAD_ATTRIBUTE);
        // The selected format has at least RGB8. Its 24 bits therefore are 8 each.
        *value = 8;
        return GL_TRUE;
    }
    if (attribute == AGL_PIXEL_SIZE) {
        GLint color, alpha;
        if (!fromCGL(CGLDescribePixelFormat(cgl, 0, kCGLPFAColorSize, &color)) ||
            !fromCGL(CGLDescribePixelFormat(cgl, 0, kCGLPFAAlphaSize, &alpha))) return GL_FALSE;
        *value = color + alpha;
        return GL_TRUE;
    }
    CGLPixelFormatAttribute mapped = formatAttribute(attribute);
    if (!mapped) return error(AGL_BAD_ATTRIBUTE);
    return fromCGL(CGLDescribePixelFormat(cgl, 0, mapped, value));
}

AGLPixelFormat aglNextPixelFormat(AGLPixelFormat format) {
    if (!format) error(AGL_BAD_PIXELFMT);
    // The CGL backend supplies exactly one format.
    return NULL;
}

void aglDestroyPixelFormat(AGLPixelFormat format) {
    fromCGL(CGLDestroyPixelFormat((CGLPixelFormatObj)format));
}

GLboolean aglGetCGLPixelFormat(AGLPixelFormat format, void **value) {
    if (!value) return error(AGL_BAD_POINTER);
    *value = (CGLPixelFormatObj)format;
    return format ? GL_TRUE : error(AGL_BAD_PIXELFMT);
}

AGLContext aglCreateContext(AGLPixelFormat format, AGLContext share) {
    CGLContextObj context = NULL;
    if (!fromCGL(CGLCreateContext((CGLPixelFormatObj)format, (CGLContextObj)share, &context)))
        return NULL;
    return (AGLContext)context;
}

GLboolean aglDestroyContext(AGLContext context) {
    if (!context) return error(AGL_BAD_CONTEXT);
    CGLContextObj cgl = (CGLContextObj)context;
    if (CGLGetCurrentContext() == cgl && !aglSetCurrentContext(NULL)) return GL_FALSE;
    if (!fromCGL(CGLDestroyContext(cgl))) return GL_FALSE;
    if (currentAGL == context) currentAGL = NULL;
    return GL_TRUE;
}

GLboolean aglGetCGLContext(AGLContext context, void **value) {
    if (!value) return error(AGL_BAD_POINTER);
    *value = (CGLContextObj)context;
    return context ? GL_TRUE : error(AGL_BAD_CONTEXT);
}

GLboolean aglSetCurrentContext(AGLContext context) {
    if (!fromCGL(CGLSetCurrentContext((CGLContextObj)context))) return GL_FALSE;
    currentAGL = context;
    return GL_TRUE;
}

AGLContext aglGetCurrentContext(void) {
    if ((CGLContextObj)currentAGL != CGLGetCurrentContext()) currentAGL = NULL;
    return currentAGL;
}

GLboolean aglSetDrawable(AGLContext context, AGLDrawable drawable) {
    if (!context) return error(AGL_BAD_CONTEXT);
    // A Carbon CGrafPtr cannot identify a Mine AppKit window or EGL surface.
    if (drawable) return error(AGL_BAD_DRAWABLE);
    return fromCGL(mine_cgl_drawable((CGLContextObj)context, 0, 0, 0));
}

AGLDrawable aglGetDrawable(AGLContext context) {
    if (!context) error(AGL_BAD_CONTEXT);
    // Detached and CGL-backed bitmap contexts have no Carbon graphics port.
    return NULL;
}

GLboolean aglSetFullScreen(AGLContext context, GLsizei width, GLsizei height,
                           GLsizei frequency, GLint device) {
    if (!context) return error(AGL_BAD_CONTEXT);
    if (width < 0 || height < 0 || frequency < 0 || device < 0) return error(AGL_BAD_VALUE);
    return error(AGL_BAD_FULLSCREEN);
}

GLboolean aglUpdateContext(AGLContext context) {
    return error(context ? AGL_BAD_DRAWABLE : AGL_BAD_CONTEXT);
}

void aglSwapBuffers(AGLContext context) {
    fromCGL(CGLFlushDrawable((CGLContextObj)context));
}

static CGLContextParameter contextParameter(GLenum parameter) {
    switch (parameter) {
    case AGL_SWAP_INTERVAL: return kCGLCPSwapInterval;
    case AGL_SURFACE_OPACITY: return kCGLCPSurfaceOpacity;
    default: return 0;
    }
}

GLboolean aglSetInteger(AGLContext context, GLenum parameter, const GLint *values) {
    if (!context) return error(AGL_BAD_CONTEXT);
    if (!values) return error(AGL_BAD_POINTER);
    CGLContextParameter mapped = contextParameter(parameter);
    return mapped ? fromCGL(CGLSetParameter((CGLContextObj)context, mapped, values)) : error(AGL_BAD_ENUM);
}

GLboolean aglGetInteger(AGLContext context, GLenum parameter, GLint *values) {
    if (!context) return error(AGL_BAD_CONTEXT);
    if (!values) return error(AGL_BAD_POINTER);
    CGLContextParameter mapped = contextParameter(parameter);
    return mapped ? fromCGL(CGLGetParameter((CGLContextObj)context, mapped, values)) : error(AGL_BAD_ENUM);
}
