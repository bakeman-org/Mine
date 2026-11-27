/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
@interface AlphaView : NSView
@property NSUInteger layouts,draws;
@end
@implementation AlphaView
- (void)layout {++_layouts;[super layout];}
- (void)drawRect:(NSRect)dirty {++_draws;[NSColor.redColor setFill];NSRectFill(self.bounds);}
@end
@interface AlphaDelegate : NSObject <NSWindowDelegate>
@property NSUInteger phase;
@property(retain) AlphaView *view;
@property BOOL closed;
@end
@implementation AlphaDelegate
- (BOOL)windowShouldClose:(NSWindow *)window {
    CHECK(window.visible);
    switch(_phase++) {
    case 0:
        // The normal application update must submit the first visible frame.
        window.alphaValue=.5;window.title=@"alpha:positive";return NO;
    case 1:
        window.alphaValue=0;window.title=@"alpha:zero";[window displayIfNeeded];return NO;
    case 2: {
        [window orderOut:nil];CHECK(!window.visible);
        window.alphaValue=0;window.title=@"Alpha reopened";_view.needsLayout=YES;
        [window orderFront:nil];CHECK(window.visible);
        NSUInteger draws=_view.draws,layouts=_view.layouts;
        _view.needsLayout=YES;[window display];
        CHECK(_view.draws>draws && _view.layouts>layouts && !window.viewsNeedDisplay);
        window.title=@"alpha:reopened-hidden";return NO;
    }
    case 3:
        window.alphaValue=.5;window.title=@"alpha:reopened-positive";return NO;
    case 4:return YES;
    default:CHECK(NO);return NO;
    }
}
- (void)windowWillClose:(NSNotification *)notification {CHECK(_phase==5);_closed=YES;[NSApp stop:nil];}
- (void)dealloc {[_view release];[super dealloc];}
@end
int main(void){@autoreleasepool{
    NSApplication *app=NSApplication.sharedApplication;
    NSWindow *window=[[NSWindow alloc]initWithContentRect:NSMakeRect(0,0,64,48)
        styleMask:0 backing:NSBackingStoreBuffered defer:YES];window.releasedWhenClosed=NO;
    AlphaView *view=[[[AlphaView alloc]initWithFrame:NSMakeRect(0,0,64,48)]autorelease];
    window.contentView=view;window.title=@"Alpha initial";window.alphaValue=0;
    AlphaDelegate *delegate=[[[AlphaDelegate alloc]init]autorelease];delegate.view=view;window.delegate=delegate;
    NSGraphicsContext *context=NSGraphicsContext.currentContext;
    view.needsLayout=YES;[window orderFront:nil];CHECK(window.visible && view.layouts && view.draws);
    NSUInteger layouts=view.layouts,draws=view.draws;
    view.needsLayout=YES;[window display];
    CHECK(view.layouts>layouts && view.draws>draws && !window.viewsNeedDisplay);
    CHECK(NSGraphicsContext.currentContext==context);
    window.title=@"alpha:hidden";
    NSTimer *timeout=[NSTimer scheduledTimerWithTimeInterval:5 repeats:NO block:^(NSTimer *timer){fprintf(stderr,"alpha fixture timeout phase=%lu\n",(unsigned long)delegate.phase);abort();}];
    [app run];[timeout invalidate];
    CHECK(delegate.closed && delegate.phase==5 && !window.visible && view.draws>=7);
    [window release];
}puts("window-alpha:initial zero preserves visible layout draw without mapping; first positive mapped-zero and reopen lifecycle");return 0;}
