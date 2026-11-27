/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
@interface NSGraphicsContext (ProbeBitmap)
+ (instancetype)mineContextWithPixels:(uint32_t *)pixels width:(NSUInteger)width height:(NSUInteger)height;
@end
@interface NSView (ProbeTree)
- (void)mineDrawTreeInContext:(NSGraphicsContext *)context;
@end
@interface AnimationDelegate : NSObject <NSAnimationDelegate>
@property int ended, stopped, marked;
@property BOOL deny;
@end
@implementation AnimationDelegate
- (BOOL)animationShouldStart:(NSAnimation *)animation { return !_deny; }
- (void)animationDidEnd:(NSAnimation *)animation { CHECK(NSThread.isMainThread && !animation.animating); ++_ended; }
- (void)animationDidStop:(NSAnimation *)animation { CHECK(!animation.animating); ++_stopped; }
- (void)animation:(NSAnimation *)animation didReachProgressMark:(NSAnimationProgress)p { ++_marked; }
@end
@interface AnimationPaint : NSView
@end
@implementation AnimationPaint
- (void)drawRect:(NSRect)rect { [NSColor.redColor setFill]; NSRectFill(rect); }
@end
static void pumpUntil(NSAnimation *a, NSAnimation *b) {
    NSDate *limit=[NSDate dateWithTimeIntervalSinceNow:2];
    while ((a.animating || b.animating) && limit.timeIntervalSinceNow>0)
        [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:limit];
    CHECK(!a.animating && !b.animating);
}
int main(void) {
    @autoreleasepool {
        AnimationDelegate *delegate=[AnimationDelegate new];
        AnimationPaint *view=[[[AnimationPaint alloc] initWithFrame:NSMakeRect(0,0,8,8)] autorelease];
        NSViewAnimation *fade=[[[NSViewAnimation alloc] initWithViewAnimations:@[
            @{NSViewAnimationTargetKey:view,NSViewAnimationEffectKey:NSViewAnimationFadeOutEffect}
        ]] autorelease];
        fade.animationCurve=NSAnimationLinear;
        fade.currentProgress=.5;
        CHECK(view.alphaValue==.5 && !view.hidden && !fade.animating);
        uint32_t *pixels=calloc(64,sizeof(*pixels));
        NSGraphicsContext *gc=[NSGraphicsContext mineContextWithPixels:pixels width:8 height:8];
        [NSGraphicsContext setCurrentContext:gc]; [view mineDrawTreeInContext:gc];
        CHECK(pixels[9]==0x80800000); [NSGraphicsContext setCurrentContext:nil];
        fade.currentProgress=0;
        fade.duration=.04; fade.frameRate=120; fade.delegate=delegate;
        NSRect end=NSMakeRect(12,14,30,20);
        NSViewAnimation *resize=[[[NSViewAnimation alloc] initWithViewAnimations:@[
            @{NSViewAnimationTargetKey:view,NSViewAnimationEndFrameKey:[NSValue valueWithRect:end],
              NSViewAnimationEffectKey:NSViewAnimationFadeInEffect}
        ]] autorelease];
        resize.duration=.04; resize.delegate=delegate;
        [resize startWhenAnimation:fade reachesProgress:1];
        [fade addProgressMark:.5]; [fade startAnimation];
        CHECK(fade.animating && !resize.animating);
        pumpUntil(fade,resize);
        CHECK(delegate.ended==2 && delegate.stopped==0 && delegate.marked>=2);
        CHECK(NSEqualRects(view.frame,end) && !view.hidden && view.alphaValue==1);
        [resize clearStartAnimation];

        // A stopped NSViewAnimation snaps its frame to the destination but retains progress.
        resize.duration=3; [resize startAnimation]; resize.currentProgress=.3;
        [resize stopAnimation];
        CHECK(!resize.animating && resize.currentProgress==.3f && NSEqualRects(view.frame,end));
        CHECK(delegate.stopped==1 && delegate.ended==2);
        delegate.deny=YES; [resize startAnimation]; CHECK(!resize.animating);
        delegate.deny=NO;
        NSAnimation *blocking=[[[NSAnimation alloc] initWithDuration:.025 animationCurve:NSAnimationLinear] autorelease];
        blocking.delegate=delegate; [blocking startAnimation];
        CHECK(!blocking.animating && blocking.currentProgress==1 && delegate.ended==3);
        blocking.duration=0; [blocking startAnimation]; CHECK(blocking.currentProgress==1 && delegate.ended==4);

        NSAnimation *clock=[[[NSAnimation alloc] initWithDuration:.04 animationCurve:NSAnimationLinear] autorelease];
        clock.animationBlockingMode=NSAnimationNonblocking;
        resize.duration=3; resize.currentProgress=0;
        [resize stopWhenAnimation:clock reachesProgress:.5];
        [resize startAnimation]; [clock startAnimation]; pumpUntil(clock,resize);
        CHECK(delegate.stopped==2 && resize.currentProgress<1);
        [resize clearStopAnimation];
        NSViewAnimation *copy=[resize copy];
        CHECK(copy.viewAnimations.count==1 && !copy.animating && copy.duration==3); [copy release];
        [delegate release];
    }
    puts("view-animation:timed fade pixels frame chaining stop progress delegate and blocking loop");
    return 0;
}
