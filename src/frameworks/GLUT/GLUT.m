/* SPDX-License-Identifier: MIT -- independent GLUT API over Mine AppKit and CGL. */
#import <AppKit/NSApplication.h>
#import <Foundation/NSRunLoop.h>
#import <Foundation/NSThread.h>
#import <Foundation/NSTimer.h>
#include <GLUT/glut.h>
#include <OpenGL/OpenGL.h>
#include <limits.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

static unsigned int displayMode = GLUT_RGBA | GLUT_SINGLE;
static int initialX = -1, initialY = -1;
static int initialWidth = 300, initialHeight = 300;
static pthread_once_t clockOnce = PTHREAD_ONCE_INIT;
static uint64_t startedAt;

static void startClock(void) {
    startedAt = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
}

void glutInit(int *argc, char **argv) {
    // The AppKit backend has no GLUT-specific command line options.
    (void)argc;
    (void)argv;
    pthread_once(&clockOnce, startClock);
    if (NSThread.isMainThread)
        [NSApplication sharedApplication];
}

void glutInitDisplayMode(unsigned int mode) {
    displayMode = mode;
}

void glutInitWindowPosition(int x, int y) {
    initialX = x;
    initialY = y;
}

void glutInitWindowSize(int width, int height) {
    if (width > 0 && height > 0) {
        initialWidth = width;
        initialHeight = height;
    }
}

static int displayModePossible(void) {
    unsigned int mode = displayMode;
    if (mode & ~(GLUT_DOUBLE | GLUT_ALPHA | GLUT_DEPTH | GLUT_STENCIL))
        return 0;
    const CGLPixelFormatAttribute attributes[] = {
        kCGLPFAWindow, kCGLPFAColorSize, 24,
        kCGLPFAAlphaSize, mode & GLUT_ALPHA ? 8 : 0,
        kCGLPFADepthSize, mode & GLUT_DEPTH ? 24 : 0,
        kCGLPFAStencilSize, mode & GLUT_STENCIL ? 8 : 0,
        mode & GLUT_DOUBLE ? kCGLPFADoubleBuffer : 0, 0,
    };
    CGLPixelFormatObj format = NULL;
    GLint count = 0;
    CGLError error = CGLChoosePixelFormat(attributes, &format, &count);
    if (format)
        CGLReleasePixelFormat(format);
    return error == kCGLNoError && count > 0;
}

int glutGet(GLenum state) {
    switch (state) {
    case GLUT_DISPLAY_MODE_POSSIBLE: return displayModePossible();
    case GLUT_INIT_WINDOW_X: return initialX;
    case GLUT_INIT_WINDOW_Y: return initialY;
    case GLUT_INIT_WINDOW_WIDTH: return initialWidth;
    case GLUT_INIT_WINDOW_HEIGHT: return initialHeight;
    case GLUT_INIT_DISPLAY_MODE: return (int)displayMode;
    case GLUT_ELAPSED_TIME: {
        pthread_once(&clockOnce, startClock);
        uint64_t now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
        uint64_t milliseconds = now >= startedAt ? (now - startedAt) / 1000000 : 0;
        return milliseconds > INT_MAX ? INT_MAX : (int)milliseconds;
    }
    default: return -1;
    }
}

int glutExtensionSupported(const char *extension) {
    if (!extension || !*extension || strpbrk(extension, " \t\r\n"))
        return 0;
    CGLContextObj context = CGLGetCurrentContext();
    if (!context)
        return 0;
    GLint profile = kCGLOGLPVersion_Legacy;
    CGLDescribePixelFormat(CGLGetPixelFormat(context), 0, kCGLPFAOpenGLProfile, &profile);
    if (profile >= kCGLOGLPVersion_3_2_Core) {
        const GLenum numberOfExtensions = 0x821D; // GL_NUM_EXTENSIONS
        GLint count = 0;
        glGetIntegerv(numberOfExtensions, &count);
        for (GLint i = 0; i < count; ++i) {
            const char *name = (const char *)glGetStringi(GL_EXTENSIONS, (GLuint)i);
            if (name && !strcmp(name, extension))
                return 1;
        }
        return 0;
    }
    const char *names = (const char *)glGetString(GL_EXTENSIONS);
    if (!names)
        return 0;
    size_t length = strlen(extension);
    for (const char *match = strstr(names, extension); match; match = strstr(match + 1, extension))
        if ((match == names || match[-1] == ' ') &&
            (!match[length] || match[length] == ' '))
            return 1;
    return 0;
}

void glutTimerFunc(unsigned int milliseconds, void (*callback)(int), int value) {
    if (!callback)
        return;
    @autoreleasepool {
        NSTimer *timer = [NSTimer timerWithTimeInterval:milliseconds / 1000.0
            repeats:NO block:^(NSTimer *unused) {
                (void)unused;
                callback(value);
            }];
        [NSRunLoop.mainRunLoop addTimer:timer forMode:NSDefaultRunLoopMode];
    }
}

void glutMainLoop(void) {
    if (!NSThread.isMainThread)
        return;
    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        if (app.running)
            return;
        [app run];
    }
    exit(EXIT_SUCCESS);
}
