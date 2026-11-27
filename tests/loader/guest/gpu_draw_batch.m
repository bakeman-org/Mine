/* SPDX-License-Identifier: MIT -- real Mach-O CGL/AppKit batch boundaries. */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
#import <OpenGL/OpenGL.h>
#import <objc/runtime.h>
#include <mine/ui_gpu_abi.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#import "../../../src/frameworks/AppKit/MineCanvas.h"
@interface NSView (BatchProbe)
- (void)mineDrawTreeInContext:(NSGraphicsContext *)context;
@end
static CGLContextObj guestContext;
static GLuint framebuffer;
static unsigned boundaryChecks;
static unsigned char externalPixels[8*8*4];
static void boundary(void) {
    CHECK(CGLGetCurrentContext()==guestContext);
    GLint viewport[4],fbo=0;glGetIntegerv(GL_VIEWPORT,viewport);glGetIntegerv(GL_FRAMEBUFFER_BINDING,&fbo);
    CHECK(viewport[0]==1&&viewport[1]==2&&viewport[2]==5&&viewport[3]==4&&(GLuint)fbo==framebuffer);
    unsigned char p[8*8*4];glReadPixels(0,0,8,8,GL_RGBA,GL_UNSIGNED_BYTE,p);
    CHECK(!memcmp(p,externalPixels,sizeof(p))&&glGetError()==GL_NO_ERROR);
    ++boundaryChecks;
}
@interface BatchScene : NSView
@end
@implementation BatchScene
- (void)drawRect:(NSRect)dirty {
    boundary();
    [NSColor.whiteColor setFill];NSRectFill(self.bounds);boundary();
    for(unsigned i=0;i<100;i++) {
        [[NSColor colorWithSRGBRed:(i%5)/4.0 green:(i%7)/6.0 blue:.4 alpha:.7] setFill];
        NSRectFill(NSMakeRect((i*13)%150,(i*7)%70,16,13));boundary();
    }
    NSBezierPath *clip=[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(20,15,100,60)];
    [NSGraphicsContext saveGraphicsState];[clip addClip];boundary();
    [NSColor.blueColor setFill];NSRectFill(NSMakeRect(0,0,180,100));boundary();
    [@"GPU 桌面" drawAtPoint:NSMakePoint(22,35) withAttributes:@{NSFontAttributeName:[NSFont systemFontOfSize:12],NSForegroundColorAttributeName:NSColor.whiteColor}];boundary();
    [NSGraphicsContext restoreGraphicsState];boundary();
}
@end
static uint64_t renderer(unsigned width,unsigned height) {
    uint64_t h=mine_ui_gpu_create(width,height,4);CHECK(h);boundary();return h;
}
static void draw(BatchScene *view,uint64_t h,unsigned scale,BOOL batched,uint32_t *pixels) {
    unsigned width=180*scale,height=100*scale;
    CHECK(!mine_ui_gpu_begin(h,0));boundary();
    if(batched){CHECK(!mine_ui_gpu_batch_begin(h));boundary();}
    NSGraphicsContext *previous=[NSGraphicsContext.currentContext retain];
    NSGraphicsContext *gpu=[NSGraphicsContext mineContextWithGPU:h width:width height:height backingScale:scale];
    @try {
        [NSGraphicsContext setCurrentContext:gpu];[view mineDrawTreeInContext:gpu];
        CHECK(!gpu.mineGPUFailure);
        if(batched){CHECK(!mine_ui_gpu_batch_end(h));boundary();}
    } @finally {
        if(batched)mine_ui_gpu_batch_cancel(h);
        [NSGraphicsContext setCurrentContext:previous];[previous release];
    }
    CHECK(!mine_ui_gpu_readback(h,pixels,width*height));boundary();
}
static uint64_t foreignHandle;
static void *foreign(void *unused) {
    CHECK(mine_ui_gpu_batch_begin(foreignHandle)==-1);
    CHECK(mine_ui_gpu_batch_end(foreignHandle)==-1);
    return NULL;
}
@interface ThrowingWindowView : NSView
@property BOOL throwNow,nest;
@property(assign) NSWindow *other;
@end
@implementation ThrowingWindowView
- (void)drawRect:(NSRect)dirty {
    boundary();[NSColor.redColor setFill];NSRectFill(self.bounds);boundary();
    if(_nest) {[_other display];boundary();}
    if(_throwNow)@throw [NSException exceptionWithName:@"BatchProbeException" reason:@"authored draw exception" userInfo:nil];
}
@end
static uint64_t windowRenderer(NSWindow *window) {
    Ivar ivar=class_getInstanceVariable(NSWindow.class,"_gpuUI");CHECK(ivar);
    return *(uint64_t *)((char *)window+ivar_getOffset(ivar));
}
static void windowException(void) {
    [NSApplication sharedApplication];
    NSWindow *one=[[[NSWindow alloc]initWithContentRect:NSMakeRect(30,30,180,100) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES]autorelease];
    NSWindow *two=[[[NSWindow alloc]initWithContentRect:NSMakeRect(240,30,180,100) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES]autorelease];
    one.releasedWhenClosed=two.releasedWhenClosed=NO;one.title=@"Draw batch outer";two.title=@"Draw batch inner";
    ThrowingWindowView *outer=[[[ThrowingWindowView alloc]initWithFrame:NSMakeRect(0,0,180,100)]autorelease];
    ThrowingWindowView *inner=[[[ThrowingWindowView alloc]initWithFrame:NSMakeRect(0,0,180,100)]autorelease];
    one.contentView=outer;two.contentView=inner;outer.other=two;
    [one orderFront:nil];[two orderFront:nil];[one display];[two display];boundary();
    uint64_t first=windowRenderer(one),second=windowRenderer(two);CHECK(first&&second&&first!=second);
    outer.nest=YES;[two setViewsNeedDisplay:YES];[one display];boundary();
    outer.throwNow=YES;BOOL caught=NO;
    @try {[one display];} @catch(NSException *exception) {CHECK([exception.name isEqual:@"BatchProbeException"]);caught=YES;}
    CHECK(caught);boundary();
    // This succeeds only if NSWindow's real @finally ended/cancelled its batch.
    CHECK(!mine_ui_gpu_batch_begin(first));boundary();CHECK(!mine_ui_gpu_batch_cancel(first));boundary();
    outer.throwNow=NO;[one display];boundary();
    CHECK(windowRenderer(one)==first&&windowRenderer(two)==second);
    [two close];[one close];boundary();
    puts("draw-batch-window:real nested windows and draw exception cancel restored guest CGL");
}
int main(int argc,char **argv) {@autoreleasepool {
    CGLPixelFormatObj format;GLint count;
    CGLPixelFormatAttribute attributes[]={kCGLPFAOffScreen,kCGLPFAColorSize,24,kCGLPFAAlphaSize,8,0};
    CHECK(!CGLChoosePixelFormat(attributes,&format,&count)&&count==1);
    CHECK(!CGLCreateContext(format,NULL,&guestContext));CGLReleasePixelFormat(format);
    CHECK(!CGLSetCurrentContext(guestContext));
    GLuint texture;glGenTextures(1,&texture);glBindTexture(GL_TEXTURE_2D,texture);
    glTexImage2D(GL_TEXTURE_2D,0,GL_RGBA8,8,8,0,GL_RGBA,GL_UNSIGNED_BYTE,NULL);
    glGenFramebuffers(1,&framebuffer);glBindFramebuffer(GL_FRAMEBUFFER,framebuffer);
    glFramebufferTexture2D(GL_FRAMEBUFFER,GL_COLOR_ATTACHMENT0,GL_TEXTURE_2D,texture,0);
    CHECK(glCheckFramebufferStatus(GL_FRAMEBUFFER)==GL_FRAMEBUFFER_COMPLETE);
    glViewport(1,2,5,4);glClearColor(.25,.5,.75,1);glClear(GL_COLOR_BUFFER_BIT);glReadPixels(0,0,8,8,GL_RGBA,GL_UNSIGNED_BYTE,externalPixels);CHECK(glGetError()==GL_NO_ERROR);boundary();
    if(argc>1&&!strcmp(argv[1],"--window"))windowException();
    else {
        BatchScene *view=[[[BatchScene alloc]initWithFrame:NSMakeRect(0,0,180,100)]autorelease];
        for(unsigned scale=1;scale<=2;scale++) {
            unsigned width=180*scale,height=100*scale;
            uint64_t h=renderer(width,height),other=renderer(width,height);
            uint32_t *normal=calloc(width*height,4),*batched=calloc(width*height,4);CHECK(normal&&batched);
            draw(view,h,scale,NO,normal);draw(view,h,scale,YES,batched);
            CHECK(!memcmp(normal,batched,width*height*4));
            CHECK(!mine_ui_gpu_batch_begin(h));boundary();CHECK(!mine_ui_gpu_batch_begin(other));boundary();
            struct mine_ui_gpu_state s={1,0,0,1,0,0,0,0,width,height,0xffff0000,MINE_UI_COPY,0};
            struct mine_ui_gpu_rect rect={0,0,20,20};
            CHECK(!mine_ui_gpu_rect(h,&s,&rect));boundary();s.color=0xff0000ff;
            CHECK(!mine_ui_gpu_rect(other,&s,&rect));boundary();
            CHECK(!mine_ui_gpu_batch_end(other));boundary();CHECK(!mine_ui_gpu_batch_end(h));boundary();
            CHECK(!mine_ui_gpu_batch_begin(h));boundary();
            @try {CHECK(!mine_ui_gpu_rect(h,&s,&rect));boundary();@throw [NSException exceptionWithName:@"Test" reason:@"cancel" userInfo:nil];}
            @catch(NSException *exception) {CHECK([exception.name isEqual:@"Test"]);}
            @finally {CHECK(!mine_ui_gpu_batch_cancel(h));boundary();}
            foreignHandle=h;pthread_t worker;CHECK(!pthread_create(&worker,NULL,foreign,NULL));CHECK(!pthread_join(worker,NULL));boundary();
            CHECK(!mine_ui_gpu_batch_begin(h));boundary();
            CHECK(!mine_ui_gpu_image(h,&s,UINT64_MAX,&rect,&rect,1,0,0));boundary();
            CHECK(mine_ui_gpu_batch_end(h)==-1);boundary();
            CHECK(!mine_ui_gpu_destroy(other)&&!mine_ui_gpu_destroy(h));boundary();
            free(normal);free(batched);
        }
        if(argc>1&&!strcmp(argv[1],"--diagnostics"))printf("{\"CGL_guest_boundaries_checked\":%u}\n",boundaryChecks);
        puts("gpu-draw-batch:AppKit1x2x pixels queued with guest CGL preserved; barriers cancel errors windows and owner");
    }
    glDeleteFramebuffers(1,&framebuffer);glDeleteTextures(1,&texture);
    CHECK(!CGLSetCurrentContext(NULL));CGLReleaseContext(guestContext);
}return 0;}
