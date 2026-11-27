/* SPDX-License-Identifier: MIT -- real-compositor EGL swap/resize/close probe. */
#import <AppKit/AppKit.h>
#include <mine/opengl_abi.h>
#include <unistd.h>
#include <stdio.h>
#include <stdlib.h>
#define CHECK(x) do { if(!(x)){fprintf(stderr,"direct GL failed %d: %s\n",__LINE__,#x);abort();} } while(0)
@interface DirectView : NSOpenGLView {
    unsigned _stop,_done,_frames,_width,_height;
}
- (void)worker:(id)unused;
- (void)stop;
- (BOOL)done;
@end
@implementation DirectView
- (BOOL)acceptsFirstResponder { return YES; }
- (void)keyDown:(NSEvent *)event {
    printf("direct-key:%s\n",event.characters.UTF8String);fflush(stdout);
    if([event.characters isEqualToString:@"q"])[self.window close];
}
- (void)reshape {
    NSSize size=[self convertSizeToBacking:self.bounds.size];
    __atomic_store_n(&_width,(unsigned)size.width,__ATOMIC_RELEASE);__atomic_store_n(&_height,(unsigned)size.height,__ATOMIC_RELEASE);
}
- (void)pattern {
    unsigned width=__atomic_load_n(&_width,__ATOMIC_ACQUIRE),height=__atomic_load_n(&_height,__ATOMIC_ACQUIRE);
    unsigned frames=__atomic_add_fetch(&_frames,1,__ATOMIC_RELAXED);
    glViewport(0,0,width,height);glDisable(GL_SCISSOR_TEST);
    glClearColor((frames/8)%2?1:0,(frames/8)%2?0:1,0,1);glClear(GL_COLOR_BUFFER_BIT);
    glEnable(GL_SCISSOR_TEST);glScissor(0,0,width/3,height/3);glClearColor(0,0,1,1);glClear(GL_COLOR_BUFFER_BIT);glDisable(GL_SCISSOR_TEST);
    [self.openGLContext flushBuffer];CHECK(glGetError()==GL_NO_ERROR);
}
- (void)drawRect:(NSRect)dirty { (void)dirty;if(!__atomic_load_n(&_frames,__ATOMIC_ACQUIRE))[self pattern]; }
- (void)worker:(id)unused {
    (void)unused;
    @autoreleasepool {
        NSOpenGLContext *context=[self.openGLContext retain];CGLContextObj c=context.CGLContextObj;
        while(!__atomic_load_n(&_stop,__ATOMIC_ACQUIRE)) {
            CHECK(!CGLLockContext(c));[context makeCurrentContext];[self pattern];CHECK(!CGLUnlockContext(c));usleep(20000);
        }
        [NSOpenGLContext clearCurrentContext];[context release];__atomic_store_n(&_done,1,__ATOMIC_RELEASE);
        if(getenv("MINE_DIRECT_NO_TIMER"))[NSApp performSelectorOnMainThread:@selector(stop:) withObject:nil waitUntilDone:NO];
    }
}
- (void)stop { __atomic_store_n(&_stop,1,__ATOMIC_RELEASE); }
- (BOOL)done { return __atomic_load_n(&_done,__ATOMIC_ACQUIRE); }
@end
@interface Backdrop : NSView @end
@implementation Backdrop
- (void)drawRect:(NSRect)dirty { (void)dirty;[[NSColor colorWithSRGBRed:.2 green:.2 blue:.2 alpha:1] setFill];NSRectFill(self.bounds); }
@end
@interface DirectDelegate : NSObject <NSWindowDelegate>
@property(assign) NSWindow *window;
@property(assign) DirectView *view;
@property double start;
@property BOOL resized,closed;
- (void)tick:(NSTimer *)timer;
- (void)overlay:(id)sender;
@end
@implementation DirectDelegate
- (void)overlay:(id)sender { (void)sender;puts("direct-overlay-click:parent-input");fflush(stdout); }
- (void)windowWillClose:(NSNotification *)note { (void)note;self.closed=YES;[self.view stop]; }
- (void)tick:(NSTimer *)timer {
    (void)timer;double elapsed=NSDate.timeIntervalSinceReferenceDate-self.start;
    if(!self.resized && elapsed>2) {
        self.resized=YES;NSRect frame=self.window.frame;frame.size=NSMakeSize(440,280);[self.window setFrame:frame display:YES];
        puts("direct-resized:440x280");fflush(stdout);
    }
    if(!self.closed && elapsed>6)[self.window close];
    if(self.closed && self.view.done) {
        uint64_t swaps=0,readbacks=0;CHECK(!mine_cgl_present_stats(self.view.openGLContext.CGLContextObj,&swaps,&readbacks));
        CHECK(swaps>30 && !readbacks);
        printf("direct-egl:swaps=%llu readbacks=%llu resize=ok close=ok worker=ok\n",(unsigned long long)swaps,(unsigned long long)readbacks);fflush(stdout);[NSApp stop:nil];
    }
}
@end
int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];NSWindow *window=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,320,200) styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO];
        window.releasedWhenClosed=NO;window.title=@"Mine direct EGL probe";
        Backdrop *backdrop=[[Backdrop alloc] initWithFrame:NSMakeRect(0,0,320,200)];window.contentView=backdrop;
        DirectView *view=[[DirectView alloc] initWithFrame:NSMakeRect(20,20,280,160)];view.wantsBestResolutionOpenGLSurface=YES;view.autoresizingMask=NSViewWidthSizable|NSViewHeightSizable;[backdrop addSubview:view];
        DirectDelegate *delegate=[DirectDelegate new];delegate.window=window;delegate.view=view;window.delegate=delegate;
        NSButton *overlay=[[NSButton alloc] initWithFrame:NSMakeRect(20,20,90,24)];overlay.title=@"Overlay";overlay.target=delegate;overlay.action=@selector(overlay:);[view addSubview:overlay];[overlay release];
        [window makeFirstResponder:view];[window makeKeyAndOrderFront:nil];[window display];CHECK(mine_cgl_direct(view.openGLContext.CGLContextObj)==1);
        delegate.start=NSDate.timeIntervalSinceReferenceDate;NSTimer *timer=getenv("MINE_DIRECT_NO_TIMER")?nil:[NSTimer scheduledTimerWithTimeInterval:.05 target:delegate selector:@selector(tick:) userInfo:nil repeats:YES];
        [NSThread detachNewThreadSelector:@selector(worker:) toTarget:view withObject:nil];puts("direct-ready:320x200");fflush(stdout);[NSApp run];[timer invalidate];
        if(getenv("MINE_DIRECT_NO_TIMER")) {
            uint64_t swaps=0,readbacks=0;CHECK(!mine_cgl_present_stats(view.openGLContext.CGLContextObj,&swaps,&readbacks));CHECK(swaps>10 && !readbacks);
            printf("direct-no-timer:swaps=%llu readbacks=%llu\n",(unsigned long long)swaps,(unsigned long long)readbacks);
        }
        [NSOpenGLContext clearCurrentContext];[view clearGLContext];window.delegate=nil;[delegate release];[view release];[backdrop release];[window release];
    }
    return 0;
}
