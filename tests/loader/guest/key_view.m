/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
int main(void) { @autoreleasepool {
    NSWindow *window=[[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,240,100)
        styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES] autorelease];
    window.releasedWhenClosed=NO;
    NSButton *a=[NSButton buttonWithTitle:@"A" target:nil action:NULL];
    NSButton *b=[NSButton buttonWithTitle:@"B" target:nil action:NULL];
    NSButton *c=[NSButton buttonWithTitle:@"C" target:nil action:NULL];
    for(NSView *view in @[a,b,c])[window.contentView addSubview:view];
    a.nextKeyView=b;b.nextKeyView=c;c.nextKeyView=a;
    CHECK(a.nextKeyView==b && b.previousKeyView==a && a.previousKeyView==c);
    CHECK(a.nextValidKeyView==b && a.previousValidKeyView==c && a.canBecomeKeyView);
    b.hidden=YES;CHECK(a.nextValidKeyView==c);
    c.enabled=NO;CHECK(!a.nextValidKeyView);
    a.hidden=YES;CHECK(!a.nextValidKeyView && !a.previousValidKeyView);
    c.enabled=YES;CHECK(a.nextValidKeyView==c);
    a.hidden=NO;b.hidden=NO;
    NSView *group=[[[NSView alloc] initWithFrame:NSMakeRect(0,0,100,50)] autorelease];
    [window.contentView addSubview:group];[group addSubview:b];group.hidden=YES;
    CHECK(!b.canBecomeKeyView && a.nextValidKeyView==c);group.hidden=NO;
    a.nextKeyView=c;CHECK(!b.previousKeyView && c.previousKeyView==a);
    a.hidden=YES;b.hidden=YES;c.hidden=YES;c.nextKeyView=b;b.nextKeyView=c;
    CHECK(!a.nextValidKeyView); // A cycle that does not return to its starting view.
    NSView *temporary=[NSView new];__weak NSView *weak=temporary;
    a.nextKeyView=temporary;[temporary release];CHECK(!weak && !a.nextKeyView);
    [a removeFromSuperview];CHECK(!a.canBecomeKeyView);
    [window close];
}puts("key-view:nonretaining links reverse hidden disabled cycles and detached views");return 0; }
