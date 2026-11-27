/* SPDX-License-Identifier: MIT -- queued keyboard events after local toplevel close. */
#import <AppKit/AppKit.h>
#include <stdio.h>
#include <stdlib.h>
#define CHECK(x) do {if(!(x)){fprintf(stderr,"closed-key line %d: %s\n",__LINE__,#x);exit(1);}}while(0)
@interface KeyProbeApp : NSApplication
@property NSUInteger orphanDowns, orphanUps, orphanFlags, menuActions;
@end
@implementation KeyProbeApp
- (void)sendEvent:(NSEvent *)e {
 if(e.windowNumber==0){
  if(e.type==NSEventTypeKeyDown)++_orphanDowns;
  if(e.type==NSEventTypeKeyUp)++_orphanUps;
  if(e.type==NSEventTypeFlagsChanged)++_orphanFlags;
 }
 [super sendEvent:e];
}
- (void)queuedCommand:(id)sender {++_menuActions;}
@end
@interface KeyProbeView : NSView
@property NSUInteger downs;
@end
@implementation KeyProbeView
- (BOOL)acceptsFirstResponder{return YES;}
- (void)keyDown:(NSEvent *)e{++_downs;}
@end
static void pumpUntil(KeyProbeApp *a,int(^done)(void)){
 NSDate *end=[NSDate dateWithTimeIntervalSinceNow:3];
 while(!done() && end.timeIntervalSinceNow>0){
  NSEvent *e=[a nextEventMatchingMask:NSEventMaskAny untilDate:[NSDate dateWithTimeIntervalSinceNow:.03] inMode:NSDefaultRunLoopMode dequeue:YES];
  if(e)[a sendEvent:e];
  [a updateWindows];
 }
 CHECK(done());
}
int main(void){@autoreleasepool{
 KeyProbeApp *a=(KeyProbeApp *)[KeyProbeApp sharedApplication];
 NSMenu *main=[NSMenu new],*submenu=[NSMenu new];NSMenuItem *root=[NSMenuItem new];root.title=@"Application";root.submenu=submenu;[main addItem:root];
 NSMenuItem *q=[[NSMenuItem alloc]initWithTitle:@"Queued command" action:@selector(queuedCommand:) keyEquivalent:@"q"];q.target=a;q.keyEquivalentModifierMask=NSEventModifierFlagCommand;[submenu addItem:q];a.mainMenu=main;
 NSWindow *control=[[NSWindow alloc]initWithContentRect:NSMakeRect(0,0,120,80)styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];control.releasedWhenClosed=NO;control.title=@"Control";
 NSWindow *doc=[[NSWindow alloc]initWithContentRect:NSMakeRect(0,0,120,80)styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];doc.releasedWhenClosed=NO;doc.title=@"Doc";
 KeyProbeView *v=[[KeyProbeView alloc]initWithFrame:NSMakeRect(0,0,120,80)];control.contentView=v;[control makeFirstResponder:v];
 [control orderFront:nil];[doc orderFront:nil];[a finishLaunching];control.title=@"phase:initial";
 pumpUntil(a,^{return a.keyWindow==doc;});
 [doc orderOut:nil];CHECK(a.keyWindow==nil);CHECK(v.downs==0);control.title=@"phase:after-close";
 pumpUntil(a,^{return a.menuActions==1 && a.orphanUps==2 && a.orphanFlags==2;});
 CHECK(a.orphanDowns==2 && a.orphanUps==2 && a.orphanFlags==2);
 CHECK(v.downs==0 && a.keyWindow==nil);
 control.title=@"phase:refocus";pumpUntil(a,^{return a.keyWindow==control;});control.title=@"phase:focused-key";
 pumpUntil(a,^{return v.downs==1;});CHECK(a.menuActions==1 && a.orphanDowns==2);
 printf("queued-close: app command=1 orphan-down=2 up=2 flags=2 regular-window-delivery=0; refocus ordinary-key=1\n");
 control.title=@"phase:done";[control close];[doc close];return 0;
}}
