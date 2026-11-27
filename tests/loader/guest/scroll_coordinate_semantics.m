/* SPDX-License-Identifier: MIT -- expected public states recorded on native macOS. */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
#include <mine/window_abi.h>
@interface NSEvent (ElasticInput)
+ (NSEvent *)mineScrollAt:(NSPoint)point flags:(NSEventModifierFlags)flags
                    time:(NSTimeInterval)time window:(NSInteger)window
                  deltaX:(CGFloat)dx deltaY:(CGFloat)dy scrollFlags:(uint32_t)scrollFlags;
@end
static void wheel(NSScrollView *scroll, CGFloat dx, CGFloat dy, BOOL precise) {
    [scroll scrollWheel:[NSEvent mineScrollAt:NSZeroPoint flags:0 time:0 window:0
                                    deltaX:dx deltaY:dy
                               scrollFlags:precise ? MINE_SCROLL_PRECISE : 0]];
}
static void settle(NSScrollView *scroll) {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:1.5];
    while (!NSEqualPoints(scroll.contentView.bounds.origin, NSZeroPoint) &&
           deadline.timeIntervalSinceNow > 0)
        [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:deadline];
    CHECK(NSEqualPoints(scroll.contentView.bounds.origin, NSZeroPoint));
}
/* The elastic input checks exercise public bounds and notifications. The
 * resistance and return curve have not been compared pixel-for-pixel to Darwin. */
static void checkElasticInput(void) {
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0,0,200,150)];
    NSView *document = [[NSView alloc] initWithFrame:NSMakeRect(0,0,400,300)];
    scroll.documentView = document;
    CHECK(scroll.horizontalScrollElasticity == NSScrollElasticityAutomatic &&
          scroll.verticalScrollElasticity == NSScrollElasticityAutomatic);
    scroll.horizontalScrollElasticity = scroll.verticalScrollElasticity = NSScrollElasticityNone;
    wheel(scroll,60,-60,YES);
    CHECK(NSEqualPoints(scroll.contentView.bounds.origin, NSZeroPoint));
    scroll.horizontalScrollElasticity = scroll.verticalScrollElasticity = NSScrollElasticityAllowed;
    wheel(scroll,60,-60,NO);
    CHECK(NSEqualPoints(scroll.contentView.bounds.origin, NSZeroPoint));
    __block int began = 0, changed = 0, ended = 0;
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    id begin = [center addObserverForName:NSScrollViewWillStartLiveScrollNotification object:scroll
                                   queue:nil usingBlock:^(NSNotification *note) { ++began; }];
    id change = [center addObserverForName:NSScrollViewDidLiveScrollNotification object:scroll
                                    queue:nil usingBlock:^(NSNotification *note) { ++changed; }];
    id end = [center addObserverForName:NSScrollViewDidEndLiveScrollNotification object:scroll
                                 queue:nil usingBlock:^(NSNotification *note) { ++ended; }];
    wheel(scroll,60,-60,YES);
    NSPoint first = scroll.contentView.bounds.origin;
    CHECK(first.x < 0 && first.x > -60 && first.y < 0 && first.y > -60);
    CHECK(NSEqualPoints([scroll.contentView constrainBoundsRect:scroll.contentView.bounds].origin,
                        NSZeroPoint));
    wheel(scroll,60,-60,YES);
    NSPoint second = scroll.contentView.bounds.origin;
    CHECK(second.x < first.x && second.x > -120 && second.y < first.y && second.y > -120);
    wheel(scroll,-20,20,YES);
    CHECK(scroll.contentView.bounds.origin.x > second.x && scroll.contentView.bounds.origin.y > second.y);
    settle(scroll);
    CHECK(began == 1 && changed > 3 && ended == 1);
    wheel(scroll,60,-60,YES);
    scroll.horizontalScrollElasticity = NSScrollElasticityNone;
    CHECK(scroll.contentView.bounds.origin.x == 0 && scroll.contentView.bounds.origin.y < 0 && ended == 1);
    scroll.verticalScrollElasticity = NSScrollElasticityNone;
    CHECK(NSEqualPoints(scroll.contentView.bounds.origin, NSZeroPoint) && ended == 2);
    [scroll.contentView scrollToPoint:NSMakePoint(-80,-80)];
    CHECK(NSEqualPoints(scroll.contentView.bounds.origin, NSZeroPoint));
    [center removeObserver:begin];[center removeObserver:change];[center removeObserver:end];
    [document release];[scroll release];

    __weak NSScrollView *weak;
    @autoreleasepool {
        scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0,0,200,150)];
        document = [[NSView alloc] initWithFrame:NSMakeRect(0,0,100,100)];
        scroll.documentView = document;
        wheel(scroll,60,-60,YES);
        CHECK(scroll.contentView.bounds.origin.x == 0 && scroll.contentView.bounds.origin.y < 0);
        scroll.verticalScrollElasticity = NSScrollElasticityNone;
        scroll.verticalScrollElasticity = NSScrollElasticityAutomatic;
        scroll.hasHorizontalScroller = YES;
        wheel(scroll,60,-60,YES);
        CHECK(scroll.contentView.bounds.origin.x < 0 && scroll.contentView.bounds.origin.y == 0);
        scroll.horizontalScrollElasticity = NSScrollElasticityNone;
        scroll.horizontalScrollElasticity = NSScrollElasticityAutomatic;
        scroll.hasVerticalScroller = YES;
        wheel(scroll,60,-60,YES);
        CHECK(scroll.contentView.bounds.origin.x == 0 && scroll.contentView.bounds.origin.y < 0);
        weak = scroll;
        [document release];[scroll release];
    }
    CHECK(!weak);
}
static void checkParent(BOOL isClip) {
    NSView *parent=[[(isClip ? NSClipView.class : NSView.class) alloc]
        initWithFrame:NSMakeRect(0,0,300,200)];
    NSView *child=[[NSView alloc] initWithFrame:NSMakeRect(0,0,300,211)];
    child.autoresizingMask=NSViewWidthSizable|NSViewHeightSizable;
    if (isClip) [(NSClipView *)parent setDocumentView:child];
    else [parent addSubview:child];
    CHECK(NSEqualPoints(parent.bounds.origin,NSZeroPoint));
    [parent setFrameSize:NSMakeSize(350,230)];
    CHECK(NSEqualRects(child.frame,NSMakeRect(0,0,350,241)));
    [parent setBoundsSize:NSMakeSize(700,460)];
    CHECK(NSEqualRects(child.frame,NSMakeRect(0,0,350,241)));
    [parent setFrameSize:NSMakeSize(400,260)];
    CHECK(NSEqualSizes(parent.bounds.size,NSMakeSize(800,520)));
    CHECK(NSEqualRects(child.frame,NSMakeRect(0,0,350,241)));
    [parent setBoundsSize:parent.frame.size];
    CHECK(NSEqualRects(child.frame,NSMakeRect(0,0,350,241)));
    [parent setFrameSize:NSMakeSize(420,270)];
    CHECK(NSEqualRects(child.frame,NSMakeRect(0,0,370,251)));
    [parent setBoundsOrigin:NSMakePoint(13,7)];
    CHECK(NSEqualPoints(parent.bounds.origin,isClip ? NSZeroPoint : NSMakePoint(13,7)));
    [child release];[parent release];
}
static void checkEmptyClipAndAncestorScale(void) {
    NSClipView *clip=[[NSClipView alloc] initWithFrame:NSMakeRect(0,0,300,200)];
    clip.bounds=NSMakeRect(13,7,300,200);
    CHECK(NSEqualRects(clip.bounds,NSMakeRect(13,7,300,200)));
    clip.bounds=NSMakeRect(30,40,600,400);
    CHECK(NSEqualRects(clip.bounds,NSMakeRect(30,40,600,400)));
    NSView *fixed=[[NSView alloc] initWithFrame:NSMakeRect(20,30,320,240)];
    clip.documentView=fixed;
    CHECK(NSEqualRects(clip.bounds,NSMakeRect(20,30,600,400)));
    clip.documentView=nil;
    CHECK(NSEqualRects(clip.bounds,NSMakeRect(20,30,600,400)));
    clip.bounds=NSMakeRect(13,7,300,200);
    CHECK(NSEqualRects(clip.bounds,NSMakeRect(13,7,300,200)));
    [fixed release];[clip release];
    NSView *outer=[[NSView alloc] initWithFrame:NSMakeRect(0,0,600,400)];
    outer.bounds=NSMakeRect(0,0,1200,800);
    NSView *inner=[[NSView alloc] initWithFrame:NSMakeRect(0,0,300,200)];[outer addSubview:inner];
    NSView *child=[[NSView alloc] initWithFrame:NSMakeRect(0,0,200,100)];
    child.autoresizingMask=NSViewWidthSizable|NSViewHeightSizable;[inner addSubview:child];
    inner.frame=NSMakeRect(0,0,350,230);
    CHECK(NSEqualRects(child.frame,NSMakeRect(0,0,250,130)));
    [child release];[inner release];[outer release];
}
int main(void) {
    @autoreleasepool {
        checkParent(NO);checkParent(YES);checkEmptyClipAndAncestorScale();checkElasticInput();
        NSScrollView *scroll=[[NSScrollView alloc] initWithFrame:NSMakeRect(0,0,300,200)];
        CHECK(scroll.flipped);
        scroll.borderType=NSNoBorder;scroll.scrollerStyle=NSScrollerStyleLegacy;
        scroll.hasVerticalScroller=YES;scroll.hasHorizontalScroller=YES;
        CHECK(NSEqualRects(scroll.contentView.frame,NSMakeRect(0,0,285,185)));
        scroll.autohidesScrollers=YES;
        CHECK(NSEqualRects(scroll.contentView.frame,NSMakeRect(0,0,285,185)));
        [scroll tile];
        CHECK(NSEqualRects(scroll.contentView.frame,NSMakeRect(0,0,300,200)));
        NSView *fixed=[[NSView alloc] initWithFrame:NSMakeRect(0,0,320,240)];
        scroll.documentView=fixed;
        CHECK(NSEqualRects(scroll.contentView.frame,NSMakeRect(0,0,285,185)));
        CHECK(NSEqualPoints(scroll.contentView.bounds.origin,NSZeroPoint));
        [fixed release];[scroll release];
    }
    puts("scroll-coordinate-semantics:native frame resizing bounds scaling reset clip clamp origin flipped and deferred autohide");
    return 0;
}
