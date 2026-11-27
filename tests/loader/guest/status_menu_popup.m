/* SPDX-License-Identifier: MIT -- independent real-view/action/lifetime probe. */
#import <AppKit/AppKit.h>
#include <stdio.h>
#include <stdlib.h>
#define CHECK(x) do{if(!(x)){fprintf(stderr,"%s:%d: %s\n",__FILE__,__LINE__,#x);abort();}}while(0)
@interface NSStatusItem (PopupProbe)
- (BOOL)mineOpenViewItem:(NSMenuItem*)item orderFront:(BOOL)show;
- (NSWindow*)mineViewPopupWindow;
@end
static NSUInteger destroyed;
static __weak NSWindow *lastPopup;
static __weak NSStatusItem *lastStatus;
@interface CountedMenuView : NSView
@end
@implementation CountedMenuView
- (void)dealloc {destroyed++;[super dealloc];}
@end
@interface ButtonTarget : NSObject
@property NSUInteger calls;
@property(assign) NSButton *button;
@end
@implementation ButtonTarget
- (void)fire:(id)sender {CHECK(sender==_button);_calls++;}
@end
static void click(NSWindow *window,NSButton *button){
    NSPoint point=[button convertPoint:NSMakePoint(NSWidth(button.bounds)/2,NSHeight(button.bounds)/2) toView:nil];
    for(NSUInteger phase=0;phase<2;phase++){
        NSEvent *event=[NSEvent mouseEventWithType:phase?NSEventTypeLeftMouseUp:NSEventTypeLeftMouseDown
            location:point modifierFlags:0 timestamp:1+phase*.01 windowNumber:window.windowNumber
            context:nil eventNumber:phase clickCount:1 pressure:phase?0:1];
        [window sendEvent:event];
    }
}
static void run(void){
    NSStatusBar *bar=NSStatusBar.systemStatusBar;
    NSStatusItem *status=[[bar statusItemWithLength:NSVariableStatusItemLength]retain];
    lastStatus=status;
    NSMenu *menu=[[NSMenu alloc]initWithTitle:@"Playback"];menu.autoenablesItems=NO;
    NSMenuItem *item=[[NSMenuItem alloc]initWithTitle:@"Player" action:NULL keyEquivalent:@""];
    NSView *parent=[[NSView alloc]initWithFrame:NSMakeRect(0,0,400,200)];
    NSView *before=[[[NSView alloc]initWithFrame:NSZeroRect]autorelease],*after=[[[NSView alloc]initWithFrame:NSZeroRect]autorelease];
    CountedMenuView *view=[[CountedMenuView alloc]initWithFrame:NSMakeRect(7,9,160,60)];
    [parent addSubview:before];[parent addSubview:view];[parent addSubview:after];
    NSRect originalFrame=view.frame,originalBounds=view.bounds;
    ButtonTarget *target=[[ButtonTarget alloc]init];NSButton *button=[NSButton buttonWithTitle:@"A real action" target:target action:@selector(fire:)];
    button.frame=NSMakeRect(10,10,140,32);target.button=button;[view addSubview:button];
    item.view=view;[menu addItem:item];status.menu=menu;
    for(NSUInteger round=0;round<20;round++){@autoreleasepool{
        CHECK([status mineOpenViewItem:item orderFront:NO]);NSWindow *window=[status mineViewPopupWindow];
        lastPopup=window;
        CHECK(window && !window.visible && !window.canBecomeMainWindow && view.window==window);
        CHECK(item.view==view && view.superview==window.contentView && button.target==target && button.action==@selector(fire:));
        [button performClick:nil];click(window,button);CHECK(target.calls==2*(round+1));
        [window performClose:nil];CHECK(![status mineViewPopupWindow] && view.superview==parent);
        CHECK(parent.subviews[0]==before && parent.subviews[1]==view && parent.subviews[2]==after);
        CHECK(NSEqualRects(view.frame,originalFrame) && NSEqualRects(view.bounds,originalBounds));
    }}
    CHECK(!lastPopup);
    // Explicitly opening the same row toggles closed.
    CHECK([status mineOpenViewItem:item orderFront:NO]);CHECK([status mineOpenViewItem:item orderFront:NO]);CHECK(![status mineViewPopupWindow] && view.superview==parent);
    // Escape dismisses the popup through the ordinary application event path.
    CHECK([status mineOpenViewItem:item orderFront:NO]);NSWindow *escapeWindow=[status mineViewPopupWindow];
    NSEvent *escape=[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:1
        windowNumber:escapeWindow.windowNumber context:nil characters:@"\033" charactersIgnoringModifiers:@"\033" isARepeat:NO keyCode:53];
    [NSApp sendEvent:escape];CHECK(![status mineViewPopupWindow] && view.superview==parent);
    // Programmatic close does not call windowShouldClose or require key focus.
    CHECK([status mineOpenViewItem:item orderFront:NO]);NSWindow *direct=[status mineViewPopupWindow];
    CHECK(!direct.keyWindow);[direct close];CHECK(![status mineViewPopupWindow] && view.superview==parent);
    // Escape also traverses a real button's responder chain to the panel.
    CHECK([status mineOpenViewItem:item orderFront:NO]);NSWindow *focused=[status mineViewPopupWindow];
    CHECK([focused makeFirstResponder:button]);
    escape=[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:1
        windowNumber:focused.windowNumber context:nil characters:@"\033" charactersIgnoringModifiers:@"\033" isARepeat:NO keyCode:53];
    [NSApp sendEvent:escape];CHECK(![status mineViewPopupWindow] && view.superview==parent);
    CHECK([status mineOpenViewItem:item orderFront:NO]);NSWindow *losing=[status mineViewPopupWindow];[losing makeKeyWindow];
    NSWindow *other=[[NSWindow alloc]initWithContentRect:NSMakeRect(0,0,100,60) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];other.releasedWhenClosed=NO;
    [other makeKeyWindow];CHECK(![status mineViewPopupWindow] && view.superview==parent);[other close];[other release];
    // Replacing the menu closes the window and restores its real view.
    CHECK([status mineOpenViewItem:item orderFront:NO]);status.menu=[[[NSMenu alloc]initWithTitle:@"Other"]autorelease];
    CHECK(![status mineViewPopupWindow] && view.superview==parent);status.menu=menu;
    CHECK([status mineOpenViewItem:item orderFront:NO]);status.visible=NO;
    CHECK(![status mineViewPopupWindow] && view.superview==parent);status.visible=YES;
    // A view that used to be another window's contentView is restored there.
    NSWindow *oldRoot=[[NSWindow alloc]initWithContentRect:NSMakeRect(0,0,160,60) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];oldRoot.releasedWhenClosed=NO;
    oldRoot.contentView=view;originalFrame=view.frame;originalBounds=view.bounds;
    CHECK([status mineOpenViewItem:item orderFront:NO] && view.window==[status mineViewPopupWindow] && oldRoot.contentView!=view);
    [[status mineViewPopupWindow]performClose:nil];CHECK(view.window==oldRoot && oldRoot.contentView==view && NSEqualRects(view.frame,originalFrame) && NSEqualRects(view.bounds,originalBounds));
    CHECK([status mineOpenViewItem:item orderFront:NO]);[bar removeStatusItem:status];
    CHECK(![status mineViewPopupWindow] && view.window==oldRoot && !status.visible && !status.statusBar);
    oldRoot.contentView=nil;[oldRoot close];[oldRoot release];
    item.view=nil;[menu removeAllItems];[status release];[menu release];[item release];[view release];[parent release];[target release];
}
int main(void){@try{@autoreleasepool{[NSApplication sharedApplication];@autoreleasepool{run();}CHECK(destroyed==1 && !lastStatus);}}
@catch(NSException*e){fprintf(stderr,"%s: %s\n",e.name.UTF8String,e.reason.UTF8String);return 1;}
puts("status-menu-popup:real original view buttons mouse actions repeated tracking hierarchy frame root-window replacement removal lifetime");return 0;}
