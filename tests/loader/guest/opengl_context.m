/* SPDX-License-Identifier: MIT -- authored pixels, no Apple/VLC resource input. */
#include "cocoa_check.h"
#include <OpenGL/OpenGL.h>
#include <pthread.h>
#include <string.h>
static CGLContextObj mainContext,sharedContext;
static GLuint texture;
static void checkPixels(int changed) {
    unsigned char pixels[8*8*4];
    glReadPixels(0,0,8,8,GL_RGBA,GL_UNSIGNED_BYTE,pixels);
    for (int y=0;y<8;++y) for (int x=0;x<8;++x) {
        const unsigned char *p=pixels+4*(8*y+x);
        int green=changed && x>=1 && x<3 && y>=1 && y<3;
        CHECK(p[0]==(!green && y<4 ? 255:0) && p[1]==(green ? 255:0) &&
              p[2]==(!green && y>=4 ? 255:0) && p[3]==255);
    }
    CHECK(glGetError()==GL_NO_ERROR);
}
static GLuint attachTexture(void) {
    GLuint fbo;glGenFramebuffers(1,&fbo);glBindFramebuffer(GL_FRAMEBUFFER,fbo);
    glFramebufferTexture2D(GL_FRAMEBUFFER,GL_COLOR_ATTACHMENT0,GL_TEXTURE_2D,texture,0);
    CHECK(glCheckFramebufferStatus(GL_FRAMEBUFFER)==GL_FRAMEBUFFER_COMPLETE);
    return fbo;
}
static GLuint drawPattern(void) {
    glGenTextures(1,&texture);glBindTexture(GL_TEXTURE_2D,texture);
    glTexImage2D(GL_TEXTURE_2D,0,GL_RGBA8,8,8,0,GL_RGBA,GL_UNSIGNED_BYTE,NULL);
    glTexParameterf(GL_TEXTURE_2D,GL_TEXTURE_MAG_FILTER,GL_NEAREST);
    GLint width=0;glGetTexLevelParameteriv(GL_TEXTURE_2D,0,GL_TEXTURE_WIDTH,&width);CHECK(width==8);
    GLuint fbo=attachTexture();
    glViewport(0,0,8,8);glDisable(GL_DITHER);glClearColor(1,0,0,1);glClear(GL_COLOR_BUFFER_BIT);
    glEnable(GL_SCISSOR_TEST);glScissor(0,4,8,4);glClearColor(0,0,1,1);glClear(GL_COLOR_BUFFER_BIT);
    glDisable(GL_SCISSOR_TEST);glFinish();checkPixels(0);
    return fbo;
}
static void *worker(void *unused) {
    (void)unused;
    CHECK(!CGLGetCurrentContext());
    CHECK(CGLSetCurrentContext(mainContext)==kCGLBadState && !CGLGetCurrentContext());
    CHECK(CGLSetCurrentContext(sharedContext)==kCGLNoError);
    CHECK(CGLLockContext(sharedContext)==kCGLNoError && CGLLockContext(sharedContext)==kCGLNoError);
    CHECK(CGLUnlockContext(sharedContext)==kCGLNoError && CGLUnlockContext(sharedContext)==kCGLNoError);
    CHECK(CGLUnlockContext(sharedContext)==kCGLBadState);
    CHECK(glIsTexture(texture));GLuint fbo=attachTexture();checkPixels(0);
    const unsigned char green[]={0,255,0,255,0,255,0,255,0,255,0,255,0,255,0,255};
    glBindTexture(GL_TEXTURE_2D,texture);glTexSubImage2D(GL_TEXTURE_2D,0,1,1,2,2,GL_RGBA,GL_UNSIGNED_BYTE,green);
    glViewport(1,2,3,4);glFinish();checkPixels(1);glDeleteFramebuffers(1,&fbo);
    // Returning while current exercises the host-side thread cleanup.
    return NULL;
}
int main(void) {
    CGLPixelFormatObj format=(void *)1;GLint count=99,value;
    CGLPixelFormatAttribute bad[]={(CGLPixelFormatAttribute)0x7ffffffe,0};
    CHECK(CGLChoosePixelFormat(bad,&format,&count)==kCGLBadAttribute && !format && !count);
    CHECK(CGLCreateContext(NULL,NULL,&mainContext)==kCGLBadPixelFormat && !mainContext);
    CHECK(CGLLockContext(NULL)==kCGLBadContext && CGLFlushDrawable(NULL)==kCGLBadContext);
    CGLPixelFormatAttribute attrs[]={kCGLPFAOffScreen,kCGLPFAColorSize,24,kCGLPFAAlphaSize,8,0};
    CHECK(CGLChoosePixelFormat(attrs,&format,&count)==kCGLNoError && format && count==1);
    CHECK(CGLDescribePixelFormat(format,0,kCGLPFAColorSize,&value)==kCGLNoError && value==24);
    CHECK(CGLDescribePixelFormat(format,0,kCGLPFAAlphaSize,&value)==kCGLNoError && value>=8);
    CHECK(CGLDescribePixelFormat(format,1,kCGLPFAColorSize,&value)==kCGLBadValue);
    CHECK(CGLRetainPixelFormat(format)==format);CGLReleasePixelFormat(format);
    CHECK(CGLCreateContext(format,NULL,&mainContext)==kCGLNoError);
    CHECK(CGLCreateContext(format,mainContext,&sharedContext)==kCGLNoError);
    CHECK(CGLGetPixelFormat(mainContext)==format);CGLReleasePixelFormat(format);
    CHECK(CGLSetCurrentContext(mainContext)==kCGLNoError && CGLGetCurrentContext()==mainContext);
    CHECK(glGetString(GL_RENDERER) && glGetString(GL_VERSION));
    fprintf(stderr,"opengl-context:renderer=%s version=%s\n",glGetString(GL_RENDERER),glGetString(GL_VERSION));
    CHECK(CGLRetainContext(mainContext)==mainContext);CGLReleaseContext(mainContext);
    GLuint fbo=drawPattern();CHECK(CGLFlushDrawable(mainContext)==kCGLNoError);
    CHECK(CGLFlushDrawable(sharedContext)==kCGLBadState);
    pthread_t thread;CHECK(!pthread_create(&thread,NULL,worker,NULL));CHECK(!pthread_join(thread,NULL));
    CHECK(CGLGetCurrentContext()==mainContext);checkPixels(1);
    GLint viewport[4];glGetIntegerv(GL_VIEWPORT,viewport);
    CHECK(viewport[0]==0 && viewport[1]==0 && viewport[2]==8 && viewport[3]==8);
    glEnable(0x7ffffffe);CHECK(glGetError()==GL_INVALID_ENUM && glGetError()==GL_NO_ERROR);
    glDeleteFramebuffers(1,&fbo);glDeleteTextures(1,&texture);
    CHECK(CGLSetCurrentContext(sharedContext)==kCGLNoError && CGLGetCurrentContext()==sharedContext);
    CHECK(CGLSetCurrentContext(NULL)==kCGLNoError && !CGLGetCurrentContext());
    CHECK(CGLDestroyContext(sharedContext)==kCGLNoError && CGLDestroyContext(mainContext)==kCGLNoError);
    for (unsigned i=0;i<2;++i) {
        CGLPixelFormatAttribute core[]={kCGLPFAOpenGLProfile,
            i ? kCGLOGLPVersion_4_1_Core : kCGLOGLPVersion_3_2_Core,0};
        CHECK(CGLChoosePixelFormat(core,&format,&count)==kCGLNoError && count==1);
        CHECK(CGLCreateContext(format,NULL,&mainContext)==kCGLNoError);
        CHECK(CGLDestroyPixelFormat(format)==kCGLNoError && CGLSetCurrentContext(mainContext)==kCGLNoError);
        glGetIntegerv(GL_CONTEXT_PROFILE_MASK,&value);CHECK(value & GL_CONTEXT_CORE_PROFILE_BIT);
        fbo=drawPattern();glDeleteFramebuffers(1,&fbo);glDeleteTextures(1,&texture);
        CHECK(CGLSetCurrentContext(NULL)==kCGLNoError);CGLReleaseContext(mainContext);
    }
    CHECK(!strcmp(CGLErrorString(kCGLNoError),"no error") && strlen(CGLErrorString(kCGLBadValue)));
    puts("opengl-context:real RGBA framebuffer shared texture thread isolation locks profiles and errors");
    return 0;
}
