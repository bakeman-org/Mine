/* SPDX-License-Identifier: MIT -- authored inherited validation regression. */
#import <AppKit/AppKit.h>
#include <stdio.h>
#include <stdlib.h>
static unsigned checks;
#define CHECK(x) do{checks++;if(!(x)){fprintf(stderr,"window-validation:%d %s\n",__LINE__,#x);exit(1);}}while(0)
@interface ActionWindow:NSWindow
@property BOOL actionAvailable;
@property NSInteger calls;
- (void)customAction:(id)sender;
@end
@implementation ActionWindow
- (void)customAction:(id)sender{self.calls++;}
- (BOOL)validateMenuItem:(NSMenuItem *)item {
    if(item.action==@selector(customAction:))return self.actionAvailable && [super validateMenuItem:item];
    return [super validateMenuItem:item];
}
@end
static NSMenuItem *item(NSString *title,SEL selector,id target){NSMenuItem *i=[[[NSMenuItem alloc]initWithTitle:title action:selector keyEquivalent:@""]autorelease];i.target=target;return i;}
int main(void){@autoreleasepool{
    [NSApplication sharedApplication];
    NSWindow *base=[[[NSWindow alloc]initWithContentRect:NSMakeRect(0,0,100,60) styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable backing:NSBackingStoreBuffered defer:YES]autorelease];base.releasedWhenClosed=NO;
    ActionWindow *window=[[[ActionWindow alloc]initWithContentRect:NSMakeRect(0,0,100,60) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES]autorelease];window.releasedWhenClosed=NO;
    NSMenuItem *unknown=item(@"Unknown",NSSelectorFromString(@"nonexistentAction:"),base),*empty=item(@"No action",NULL,base),*undo=item(@"Undo",NSSelectorFromString(@"undo:"),base),*redo=item(@"Redo",NSSelectorFromString(@"redo:"),base);
    CHECK([base validateMenuItem:unknown]);CHECK([base validateMenuItem:empty]);CHECK(![base validateMenuItem:undo]);CHECK(![base validateMenuItem:redo]);
    CHECK([base validateMenuItem:item(@"Close",@selector(performClose:),base)]);
    CHECK([base validateMenuItem:item(@"Window front",@selector(orderFront:),base)]);
    NSMenuItem *own=item(@"Own action",@selector(customAction:),window);
    CHECK(![window validateMenuItem:own]);window.actionAvailable=YES;CHECK([window validateMenuItem:own]);CHECK([base validateMenuItem:own]);CHECK([window validateMenuItem:unknown]);
    NSMenu *menu=[[[NSMenu alloc]initWithTitle:@"Validation"]autorelease];[menu addItem:own];[menu addItem:unknown];[menu addItem:undo];[menu addItem:redo];[menu update];
    CHECK(own.enabled);CHECK(!unknown.enabled);CHECK(!undo.enabled);CHECK(!redo.enabled);[menu performActionForItemAtIndex:0];CHECK(window.calls==1);
    window.actionAvailable=NO;[menu update];CHECK(!own.enabled);[menu performActionForItemAtIndex:0];CHECK(window.calls==1);
    window.actionAvailable=YES;[menu update];CHECK(own.enabled);[menu performActionForItemAtIndex:0];CHECK(window.calls==2);
    CHECK(![window validateMenuItem:undo]);CHECK(![window validateMenuItem:redo]);
    printf("window-validation:%u checks inherited default validation target resolution and unavailable undo redo\n",checks);
}return 0;}
