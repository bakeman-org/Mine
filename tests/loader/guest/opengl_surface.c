/* SPDX-License-Identifier: MIT -- real NV12 plane uploads, no hardware decoder. */
#include <CoreFoundation/CoreFoundation.h>
#include <CoreVideo/CoreVideo.h>
#include <OpenGL/OpenGL.h>
#include <mine/pixel_abi.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define CHECK(expression)                                                                          \
    do {                                                                                           \
        if (!(expression)) {                                                                       \
            dprintf(2, "opengl_surface:%d: %s\n", __LINE__, #expression);                            \
            abort();                                                                               \
        }                                                                                          \
    } while (0)

enum { width = 10, height = 6 };
static unsigned char value(unsigned plane, unsigned x, unsigned y, unsigned component) {
    return !plane ? (unsigned char)(7 + x * 13 + y * 29)
         : !component ? (unsigned char)(11 + x * 17 + y * 37)
                      : (unsigned char)(83 + x * 23 + y * 19);
}

static void checkUnpack(GLuint pbo) {
    const GLenum names[] = {GL_PIXEL_UNPACK_BUFFER_BINDING, GL_UNPACK_ALIGNMENT,
                            GL_UNPACK_ROW_LENGTH, GL_UNPACK_SKIP_ROWS, GL_UNPACK_SKIP_PIXELS};
    const GLint expected[] = {(GLint)pbo, 8, 37, 2, 3};
    for (unsigned i = 0; i < sizeof(names) / sizeof(names[0]); ++i) {
        GLint actual = -1;
        glGetIntegerv(names[i], &actual);
        CHECK(actual == expected[i]);
    }
    CHECK(glGetError() == GL_NO_ERROR);
}

static void checkTexture(GLuint texture, unsigned plane) {
    const unsigned w = plane ? width / 2 : width, h = plane ? height / 2 : height;
    GLuint fbo;
    glGenFramebuffers(1, &fbo);
    glBindFramebuffer(GL_FRAMEBUFFER, fbo);
    glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, texture, 0);
    CHECK(glCheckFramebufferStatus(GL_FRAMEBUFFER) == GL_FRAMEBUFFER_COMPLETE);
    unsigned char pixels[width * height * 4];
    memset(pixels, 0xee, sizeof(pixels));
    glReadPixels(0, 0, w, h, GL_RGBA, GL_UNSIGNED_BYTE, pixels);
    CHECK(glGetError() == GL_NO_ERROR);
    for (unsigned y = 0; y < h; ++y) {
        for (unsigned x = 0; x < w; ++x) {
            const unsigned char *p = pixels + 4 * (y * w + x);
            CHECK(p[0] == value(plane, x, y, 0));
            CHECK(p[1] == (plane ? value(plane, x, y, 1) : 0));
            CHECK(p[2] == 0 && p[3] == 255);
        }
    }
    glDeleteFramebuffers(1, &fbo);
}

int main(void) {
    CFMutableDictionaryRef attributes = CFDictionaryCreateMutable(
        NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    int alignment = 32;
    CFNumberRef number = CFNumberCreate(NULL, kCFNumberIntType, &alignment);
    CHECK(attributes && number);
    CFDictionarySetValue(attributes, kCVPixelBufferBytesPerRowAlignmentKey, number);
    CFRelease(number);
    CVPixelBufferRef pixel = NULL;
    CHECK(CVPixelBufferCreate(NULL, width, height, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                              attributes, &pixel) == 0 && pixel);
    CFRelease(attributes);
    CHECK(CVPixelBufferGetPlaneCount(pixel) == 2 && CVPixelBufferIsPlanar(pixel));
    CHECK(CVPixelBufferLockBaseAddress(pixel, 0) == 0);
    for (unsigned plane = 0; plane < 2; ++plane) {
        const unsigned w = plane ? width / 2 : width, h = plane ? height / 2 : height;
        const unsigned elements = plane ? 2 : 1;
        size_t stride = CVPixelBufferGetBytesPerRowOfPlane(pixel, plane);
        unsigned char *data = CVPixelBufferGetBaseAddressOfPlane(pixel, plane);
        CHECK(data && stride > w * elements && stride % alignment == 0);
        CHECK(CVPixelBufferGetWidthOfPlane(pixel, plane) == w &&
              CVPixelBufferGetHeightOfPlane(pixel, plane) == h);
        memset(data, 0xd3, stride * h); // Padding must never become a visible sample.
        for (unsigned y = 0; y < h; ++y)
            for (unsigned x = 0; x < w; ++x)
                for (unsigned c = 0; c < elements; ++c)
                    data[y * stride + x * elements + c] = value(plane, x, y, c);
    }
    CHECK(CVPixelBufferUnlockBaseAddress(pixel, 0) == 0);
    IOSurfaceRef surface = CVPixelBufferGetIOSurface(pixel);
    CHECK(surface);
    CFRetain((CFTypeRef)surface);
    CVPixelBufferRelease(pixel); // The retained surface must keep both planes alive.
    for (unsigned p = 0; p < 2; ++p) {
        mine_cv_plane plane;
        CHECK(!mine_cv_surface_get_plane(surface, p, &plane));
        CHECK(plane.width == (p ? width / 2 : width) &&
              plane.height == (p ? height / 2 : height) && plane.bytes_per_element == (p ? 2 : 1));
        CHECK(plane.bytes_per_row == 32 && plane.data[0] == value(p, 0, 0, 0));
    }

    CGLPixelFormatAttribute attrs[] = {kCGLPFAOffScreen, kCGLPFAOpenGLProfile,
                                      kCGLOGLPVersion_3_2_Core, 0};
    CGLPixelFormatObj format = NULL;
    CGLContextObj context = NULL;
    GLint count = 0;
    CGLError chosen = CGLChoosePixelFormat(attrs, &format, &count);
    if (chosen != kCGLNoError)
        dprintf(2, "opengl-surface:pixel format error=%d (%s)\n", chosen, CGLErrorString(chosen));
    CHECK(chosen == kCGLNoError && count == 1);
    CHECK(CGLCreateContext(format, NULL, &context) == kCGLNoError);
    CGLReleasePixelFormat(format);
    CHECK(CGLSetCurrentContext(context) == kCGLNoError);
    fprintf(stderr, "opengl-surface:renderer=%s\n", glGetString(GL_RENDERER));
    GLuint textures[2], pbo;
    glGenTextures(2, textures);
    glGenBuffers(1, &pbo);
    glBindBuffer(GL_PIXEL_UNPACK_BUFFER, pbo);
    unsigned char poison[4096];
    memset(poison, 0xa7, sizeof(poison));
    glBufferData(GL_PIXEL_UNPACK_BUFFER, sizeof(poison), poison, GL_STATIC_DRAW);
    glPixelStorei(GL_UNPACK_ALIGNMENT, 8);
    glPixelStorei(GL_UNPACK_ROW_LENGTH, 37);
    glPixelStorei(GL_UNPACK_SKIP_ROWS, 2);
    glPixelStorei(GL_UNPACK_SKIP_PIXELS, 3);
    glPixelStorei(GL_PACK_ALIGNMENT, 1);
    CHECK(glGetError() == GL_NO_ERROR);
    for (unsigned p = 0; p < 2; ++p) {
        glBindTexture(GL_TEXTURE_2D, textures[p]);
        glTexParameterf(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_NEAREST);
        glTexParameterf(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_NEAREST);
        CHECK(CGLLockContext(context) == kCGLNoError);
        CHECK(CGLUnlockContext(context) == kCGLNoError);
        CHECK(CGLGetCurrentContext() == context);
        CHECK(CGLTexImageIOSurface2D(context, GL_TEXTURE_2D, p ? GL_RG8 : GL_R8,
                                     p ? width / 2 : width, p ? height / 2 : height,
                                     p ? GL_RG : GL_RED, GL_UNSIGNED_BYTE, surface, p) == kCGLNoError);
        checkUnpack(pbo);
        checkTexture(textures[p], p);
        checkUnpack(pbo);
    }
    CHECK(CGLTexImageIOSurface2D(NULL, GL_TEXTURE_2D, GL_R8, width, height,
                                 GL_RED, GL_UNSIGNED_BYTE, surface, 0) == kCGLBadContext);
    CHECK(CGLTexImageIOSurface2D(context, GL_TEXTURE_2D, GL_R8, width, height,
                                 GL_RED, GL_UNSIGNED_BYTE, NULL, 0) == kCGLBadAddress);
    CHECK(CGLTexImageIOSurface2D(context, GL_TEXTURE_2D, GL_R8, width, height,
                                 GL_RED, GL_UNSIGNED_BYTE, surface, 2) == kCGLBadValue);
    CHECK(CGLTexImageIOSurface2D(context, GL_TEXTURE_2D, GL_R8, width + 1, height,
                                 GL_RED, GL_UNSIGNED_BYTE, surface, 0) == kCGLBadValue);
    CHECK(CGLTexImageIOSurface2D(context, GL_TEXTURE_2D, GL_RG8, width / 2 + 1, height / 2,
                                 GL_RG, GL_UNSIGNED_BYTE, surface, 1) == kCGLBadValue);
    checkUnpack(pbo);
    // Force a real GL upload error as well as wrapper validation errors.
    CHECK(CGLTexImageIOSurface2D(context, GL_TEXTURE_2D, 0, width, height,
                                 GL_RED, GL_UNSIGNED_BYTE, surface, 0) == kCGLBadValue);
    checkUnpack(pbo);
    checkTexture(textures[1], 1);
    CFRelease((CFTypeRef)surface);
    glBindBuffer(GL_PIXEL_UNPACK_BUFFER, 0);
    glDeleteBuffers(1, &pbo);
    glDeleteTextures(2, textures);
    CHECK(CGLSetCurrentContext(NULL) == kCGLNoError);
    CHECK(CGLDestroyContext(context) == kCGLNoError);
    puts("opengl-surface:nv12 padded Y/UV pixels retained surface unpack-state errors");
    return 0;
}
