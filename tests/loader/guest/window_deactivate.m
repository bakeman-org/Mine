/* SPDX-License-Identifier: MIT -- application deactivation hides only opted-in windows. */
#import <AppKit/AppKit.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#define CHECK(v) do{if(!(v)){fprintf(stderr,"window-deactivate:%d:%s\n",__LINE__,#v);abort();}}while(0)
static NSWindow *phaseWindow;
static BOOL manualPeer;
static void phase(const char *name){
    if(manualPeer){printf("phase:%s\n",name);fflush(stdout);}
    else phaseWindow.title=[@"phase:" stringByAppendingString:[NSString stringWithUTF8String:name]];
}
static void waitFor(BOOL(^condition)(void)){
    NSDate *limit=[NSDate dateWithTimeIntervalSinceNow:8];
    while(!condition()&&limit.timeIntervalSinceNow>0)
        [NSApp nextEventMatchingMask:NSEventMaskAny untilDate:[NSDate dateWithTimeIntervalSinceNow:.01] inMode:NSDefaultRunLoopMode dequeue:YES];
    CHECK(condition());
}
static NSWindow *window(Class cls,NSString *name){
    NSWindow *w=[[cls alloc]initWithContentRect:NSMakeRect(0,0,90,60) styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable backing:NSBackingStoreBuffered defer:YES];w.releasedWhenClosed=NO;w.title=name;return w;
}
int main(int argc,char **argv){@autoreleasepool{
    manualPeer=argc==2&&!strcmp(argv[1],"--manual");CHECK(argc==1||manualPeer);
    NSApplication *app=NSApplication.sharedApplication;CHECK([app setActivationPolicy:NSApplicationActivationPolicyRegular]);
    NSWindow *doc=window(NSWindow.class,@"Doc"),*opt=window(NSWindow.class,@"Selective");
    phaseWindow=doc;
    NSWindow *panel=window(NSPanel.class,@"DefaultPanel"),*pinned=window(NSPanel.class,@"PinnedPanel"),*never=window(NSPanel.class,@"NeverShown");
    NSWindow *sheetDoc=window(NSWindow.class,@"SheetDocument"),*sheet=window(NSPanel.class,@"Sheet"),*queued=window(NSPanel.class,@"Queued");
    __block NSUInteger completions=0,queuedCompletions=0;
    CHECK(!doc.hidesOnDeactivate&&!opt.hidesOnDeactivate&&panel.hidesOnDeactivate&&pinned.hidesOnDeactivate);
    opt.hidesOnDeactivate=YES;pinned.hidesOnDeactivate=NO;CHECK(opt.hidesOnDeactivate&&!pinned.hidesOnDeactivate);
    [doc makeKeyAndOrderFront:nil];[panel orderFront:nil];[opt orderFront:nil];[pinned orderFront:nil];
    sheetDoc.hidesOnDeactivate=YES;[sheetDoc beginSheet:sheet completionHandler:^(NSModalResponse code){++completions;}];
    [sheetDoc beginSheet:queued completionHandler:^(NSModalResponse code){++queuedCompletions;}];[doc makeKeyWindow];
    phase("initial");waitFor(^BOOL{return app.keyWindow==doc;});
    phase("own-transfer");waitFor(^BOOL{return app.keyWindow==pinned;});
    CHECK(app.active&&doc.visible&&panel.visible&&opt.visible&&pinned.visible&&!never.visible);
    phase("external");waitFor(^BOOL{return !app.active;});
    CHECK(!app.keyWindow&&doc.visible&&pinned.visible&&!panel.visible&&!opt.visible&&!never.visible);
    phase("reactivate");waitFor(^BOOL{return app.active&&app.keyWindow==doc;});
    CHECK(doc.visible&&pinned.visible&&panel.visible&&opt.visible&&!never.visible&&sheet.visible&&sheet.sheetParent==sheetDoc);
    CHECK(!queued.visible&&sheetDoc.sheets.count==2&&sheetDoc.attachedSheet==sheet&&!completions&&!queuedCompletions);
    phase("second-loss");waitFor(^BOOL{return !app.active;});
    CHECK(!panel.visible&&!opt.visible);[panel orderOut:nil];[opt close];[sheetDoc orderOut:nil];
    [app activateIgnoringOtherApps:YES];CHECK(app.active&&doc.visible&&!panel.visible&&!opt.visible&&!never.visible);
    CHECK(!sheetDoc.visible&&!sheet.visible&&sheet.sheetParent==sheetDoc&&!queued.visible&&!completions&&!queuedCompletions);
    [sheetDoc orderFront:nil];CHECK(sheetDoc.visible&&sheet.visible&&sheet.sheetParent==sheetDoc&&!queued.visible);
    CHECK(sheetDoc.attachedSheet==sheet&&!completions&&!queuedCompletions);
    phase("third-focus");waitFor(^BOOL{return app.keyWindow==doc;});phase("third-loss");waitFor(^BOOL{return !app.active;});
    CHECK(!sheetDoc.visible&&!sheet.visible);[sheetDoc close];CHECK(completions==1&&queuedCompletions==1&&!sheet.sheetParent&&!queued.sheetParent);
    [app activateIgnoringOtherApps:YES];CHECK(!sheetDoc.visible&&!sheet.visible&&!queued.visible);
    phase("done");
    for(NSWindow *w in @[doc,opt,panel,pinned,never,sheet,queued,sheetDoc]){[w close];[w release];}
    puts("window-deactivate:WindowNO PanelYES focus-transfer hide restore explicit-orderOut-close never-shown parent-pending restore queue isolation");fflush(stdout);
}return 0;}
