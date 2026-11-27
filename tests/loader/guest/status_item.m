/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
#import <Foundation/Foundation.h>
@interface TrayTarget : NSObject
@property BOOL called;
@property BOOL activated, contextOpened, quit;
@property(assign) NSStatusItem *item;
@property(assign) NSMenu *menu;
@end
@implementation TrayTarget
- (void)activate:(id)sender {
    CHECK(NSThread.isMainThread && sender==_item.button);
    _activated=YES;_item.menu=_menu;_item.title=@"Mine tray activated";
}
- (void)menuWillOpen:(NSMenu *)menu {
    CHECK(NSThread.isMainThread && menu==_menu);
    _contextOpened=YES;_item.title=@"Mine tray context";
}
- (void)open:(id)sender {
    CHECK(NSThread.isMainThread && [sender tag]==42);
    _called=YES;_item.title=@"Mine tray opened";
}
- (void)quit:(id)sender {
    CHECK(NSThread.isMainThread && [sender tag]==43 && _activated && _contextOpened && _called);
    _quit=YES;
}
@end
int main(int argc,char **argv){
    __weak NSStatusItem *releasedItem=nil;
    @autoreleasepool {
        [NSApplication sharedApplication];
        NSStatusBar *bar=NSStatusBar.systemStatusBar;
        NSStatusItem *item=[[bar statusItemWithLength:NSVariableStatusItemLength] retain];
        releasedItem=item;
        CHECK(item.statusBar==bar && item.visible && item.button);
        item.title=@"Mine tray probe";
        TrayTarget *target=[[[TrayTarget alloc] init] autorelease];
        NSMenu *menu=[[[NSMenu alloc] initWithTitle:@"Media"] autorelease];
        NSMenuItem *open=[menu addItemWithTitle:@"Open media" action:@selector(open:) keyEquivalent:@""];
        open.target=target; open.tag=42;
        NSMenuItem *quit=[menu addItemWithTitle:@"Quit probe" action:@selector(quit:) keyEquivalent:@""];
        quit.target=target;quit.tag=43;
        menu.delegate=(id)target;target.item=item;target.menu=menu;
        item.target=target;item.action=@selector(activate:);
        if(argc==1)item.menu=menu;
        item.image=[NSImage imageWithSize:NSMakeSize(8,8) flipped:NO drawingHandler:^BOOL(NSRect rect){
            [NSColor.redColor setFill];NSRectFill(rect);return YES;
        }];
        item.visible=NO;CHECK(!item.visible);item.visible=YES;
        if(argc>1){
            NSDate *limit=[NSDate dateWithTimeIntervalSinceNow:12];
            while(!target.quit && limit.timeIntervalSinceNow>0)
                [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:limit];
            CHECK(target.quit);
        }
        [bar removeStatusItem:item];CHECK(!item.visible && !item.statusBar);
        [item release];
    }
    CHECK(!releasedItem); // The blocked/queued reader must not keep its owner alive.
    // Drain the reader's shutdown callback after the status item has gone.
    if(argc>1) @autoreleasepool {
        [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode
                             beforeDate:[NSDate dateWithTimeIntervalSinceNow:.05]];
    }
    puts("status:item visibility menu and lifetime");
    return 0;
}
