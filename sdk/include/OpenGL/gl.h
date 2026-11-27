/* SPDX-License-Identifier: MIT -- Mine's initial desktop OpenGL ABI subset. */
#pragma once
#include <stddef.h>
#include <stdint.h>
typedef unsigned int GLenum, GLuint, GLbitfield;
typedef int GLint, GLsizei;
typedef unsigned char GLboolean, GLubyte;
typedef float GLfloat;
typedef double GLdouble;
typedef char GLchar;
typedef ptrdiff_t GLintptr, GLsizeiptr;
typedef uint64_t GLuint64;
typedef struct __GLsync *GLsync;
#define GL_FALSE 0
#define GL_TRUE 1
#define GL_NO_ERROR 0
#define GL_INVALID_ENUM 0x0500
#define GL_INVALID_VALUE 0x0501
#define GL_INVALID_OPERATION 0x0502
#define GL_STACK_OVERFLOW 0x0503
#define GL_STACK_UNDERFLOW 0x0504
#define GL_INVALID_FRAMEBUFFER_OPERATION 0x0506
#define GL_VENDOR 0x1F00
#define GL_RENDERER 0x1F01
#define GL_VERSION 0x1F02
#define GL_EXTENSIONS 0x1F03
#define GL_RGBA 0x1908
#define GL_RGBA8 0x8058
#define GL_BGRA 0x80E1
#define GL_UNSIGNED_BYTE 0x1401
#define GL_TEXTURE_2D 0x0DE1
#define GL_TEXTURE_MIN_FILTER 0x2801
#define GL_TEXTURE_MAG_FILTER 0x2800
#define GL_TEXTURE_WRAP_S 0x2802
#define GL_TEXTURE_WRAP_T 0x2803
#define GL_TEXTURE_WIDTH 0x1000
#define GL_TEXTURE_HEIGHT 0x1001
#define GL_TEXTURE_INTERNAL_FORMAT 0x1003
#define GL_NEAREST 0x2600
#define GL_LINEAR 0x2601
#define GL_CLAMP_TO_EDGE 0x812F
#define GL_COLOR_BUFFER_BIT 0x4000
#define GL_SCISSOR_TEST 0x0C11
#define GL_DITHER 0x0BD0
#define GL_PACK_ALIGNMENT 0x0D05
#define GL_UNPACK_ALIGNMENT 0x0CF5
#define GL_OUT_OF_MEMORY 0x0505
#define GL_UNPACK_ROW_LENGTH 0x0CF2
#define GL_UNPACK_SKIP_ROWS 0x0CF3
#define GL_UNPACK_SKIP_PIXELS 0x0CF4
#define GL_PIXEL_UNPACK_BUFFER 0x88EC
#define GL_PIXEL_UNPACK_BUFFER_BINDING 0x88EF
#define GL_TEXTURE_RECTANGLE 0x84F5
#define GL_TEXTURE_BINDING_RECTANGLE 0x84F6
#define GL_RED 0x1903
#define GL_RGB 0x1907
#define GL_RG 0x8227
#define GL_R8 0x8229
#define GL_RG8 0x822B
#define GL_LUMINANCE 0x1909
#define GL_LUMINANCE_ALPHA 0x190A
#define GL_FRAMEBUFFER 0x8D40
#define GL_RENDERBUFFER 0x8D41
#define GL_COLOR_ATTACHMENT0 0x8CE0
#define GL_FRAMEBUFFER_COMPLETE 0x8CD5
#define GL_FRAMEBUFFER_BINDING 0x8CA6
#define GL_FRAMEBUFFER_ATTACHMENT_OBJECT_TYPE 0x8CD0
#define GL_FRAMEBUFFER_ATTACHMENT_OBJECT_NAME 0x8CD1
#define GL_FRAMEBUFFER_EXT GL_FRAMEBUFFER
#define GL_RENDERBUFFER_EXT GL_RENDERBUFFER
#define GL_COLOR_ATTACHMENT0_EXT GL_COLOR_ATTACHMENT0
#define GL_FRAMEBUFFER_COMPLETE_EXT GL_FRAMEBUFFER_COMPLETE
#define GL_FRAMEBUFFER_ATTACHMENT_OBJECT_TYPE_EXT GL_FRAMEBUFFER_ATTACHMENT_OBJECT_TYPE
#define GL_FRAMEBUFFER_ATTACHMENT_OBJECT_NAME_EXT GL_FRAMEBUFFER_ATTACHMENT_OBJECT_NAME
#define GL_VIEWPORT 0x0BA2
#define GL_CONTEXT_PROFILE_MASK 0x9126
#define GL_CONTEXT_CORE_PROFILE_BIT 1
#define GL_DEBUG_SOURCE_APPLICATION 0x824A
#define GL_DEBUG_TYPE_MARKER 0x8268
#define GL_DEBUG_SEVERITY_NOTIFICATION 0x826B
#define GL_VERTEX_SHADER 0x8B31
#define GL_FRAGMENT_SHADER 0x8B30
#define GL_COMPILE_STATUS 0x8B81
#define GL_LINK_STATUS 0x8B82
#define GL_INFO_LOG_LENGTH 0x8B84
#define GL_ARRAY_BUFFER 0x8892
#define GL_PIXEL_PACK_BUFFER 0x88EB
#define GL_STATIC_DRAW 0x88E4
#define GL_FLOAT 0x1406
#define GL_TRIANGLE_STRIP 0x0005
#define GL_TEXTURE0 0x84C0
#define GL_READ_FRAMEBUFFER 0x8CA8
#define GL_DRAW_FRAMEBUFFER 0x8CA9
#define GL_READ_FRAMEBUFFER_BINDING 0x8CAA
#define GL_PIXEL_PACK_BUFFER_BINDING 0x88ED
#define GL_READ_BUFFER 0x0C02
#define GL_FRONT 0x0404
#define GL_BACK 0x0405
#define GL_PACK_ROW_LENGTH 0x0D02
#define GL_PACK_SKIP_ROWS 0x0D03
#define GL_PACK_SKIP_PIXELS 0x0D04
#define GL_POINTS 0x0000
#define GL_LINES 0x0001
#define GL_LINE_LOOP 0x0002
#define GL_TRIANGLES 0x0004
#define GL_TRIANGLE_FAN 0x0006
#define GL_QUADS 0x0007
#define GL_MODELVIEW 0x1700
#define GL_PROJECTION 0x1701
#define GL_PROJECTION_MATRIX 0x0BA7
#define GL_RENDER 0x1C00
#define GL_FEEDBACK 0x1C01
#define GL_SELECT 0x1C02
#ifdef __cplusplus
extern "C" {
#endif
#define MINE_GL(ret, name, params, args) ret name params;
#include "../mine/gl_functions.def"
#undef MINE_GL
void glInsertEventMarkerEXT(GLsizei length,const GLchar *marker);
void glPushGroupMarkerEXT(GLsizei length,const GLchar *marker);
void glPopGroupMarkerEXT(void);
void glGenFencesAPPLE(GLsizei,GLuint *);
void glDeleteFencesAPPLE(GLsizei,const GLuint *);
void glSetFenceAPPLE(GLuint);
GLboolean glFinishFenceAPPLE(GLuint);
void glFinishObjectAPPLE(GLenum,GLint);
GLboolean glTestObjectAPPLE(GLenum,GLuint);
void glFlushRenderAPPLE(void);
GLenum glObjectPurgeableAPPLE(GLenum,GLuint,GLenum);
GLenum glObjectUnpurgeableAPPLE(GLenum,GLuint,GLenum);
void glTextureRangeAPPLE(GLenum,GLsizei,const void *);
void glBindFramebufferEXT(GLenum,GLuint);
void glBindRenderbufferEXT(GLenum,GLuint);
GLenum glCheckFramebufferStatusEXT(GLenum);
void glDeleteFramebuffersEXT(GLsizei,const GLuint *);
void glDeleteRenderbuffersEXT(GLsizei,const GLuint *);
void glFramebufferRenderbufferEXT(GLenum,GLenum,GLenum,GLuint);
void glFramebufferTexture2DEXT(GLenum,GLenum,GLenum,GLuint,GLint);
void glGenFramebuffersEXT(GLsizei,GLuint *);
void glGenRenderbuffersEXT(GLsizei,GLuint *);
void glGetFramebufferAttachmentParameterivEXT(GLenum,GLenum,GLenum,GLint *);
GLboolean glIsRenderbufferEXT(GLuint);
void glRenderbufferStorageEXT(GLenum,GLenum,GLsizei,GLsizei);
void glBlendFuncSeparateEXT(GLenum,GLenum,GLenum,GLenum);
void glLoadTransposeMatrixd(const GLdouble *);
void glTexCoord2i(GLint,GLint);
#ifdef __cplusplus
}
#endif
