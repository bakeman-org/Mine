/* SPDX-License-Identifier: MIT -- private generic drawing/input/lifetime oracle. */
#import <AppKit/AppKit.h>
#import <mine/window_abi.h>
#include <stdio.h>
#include <stdlib.h>
#define CHECK(x) do{if(!(x)){fprintf(stderr,"custom-row:%d:%s\n",__LINE__,#x);abort();}}while(0)
@interface NSObject(RowProbe)
- (id)initWithOwner:(NSStatusItem *)owner item:(NSMenuItem *)item title:(NSString *)title;
- (NSDictionary *)snapshot;
- (void)receiveInput:(const struct mine_window_event *)input;
- (void)close;
- (NSWindow *)window;
@end
static int clicks,keys;
@interface DirtyView:NSView
@property int draws,color;
@property BOOL again,throwOnce;
@end
@implementation DirtyView
- (BOOL)isFlipped{return YES;}
- (void)drawRect:(NSRect)rect{self.draws++;[(self.color?NSColor.redColor:NSColor.greenColor)setFill];NSRectFill(self.bounds);if(self.again){self.again=NO;[self setNeedsDisplay:YES];}if(self.throwOnce){self.throwOnce=NO;@throw [NSException exceptionWithName:NSGenericException reason:@"authored draw failure" userInfo:nil];}}
- (void)keyDown:(NSEvent *)event{CHECK(event.keyCode==0&&[event.characters isEqual:@"a"]);keys++;}
@end
@interface Target:NSObject
- (void)press:(id)sender;
@end
@implementation Target
- (void)press:(id)sender{clicks++;}
@end
int main(){@autoreleasepool{[NSApplication sharedApplication];NSStatusItem *status=[[NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength]retain];NSMenu *menu=[[NSMenu alloc]initWithTitle:@"Authored"];menu.autoenablesItems=NO;NSMenuItem *item=[[NSMenuItem alloc]initWithTitle:@"Hidden by custom view" action:NULL keyEquivalent:@""];NSView *parent=[[NSView alloc]initWithFrame:NSMakeRect(0,0,500,400)];DirtyView *view=[[DirtyView alloc]initWithFrame:NSMakeRect(7,9,251,70)];view.bounds=NSMakeRect(11,13,502,140);[parent addSubview:view];NSRect frame=view.frame,bounds=view.bounds;Target *target=[Target new];NSButton *button=[NSButton buttonWithTitle:@"Original" target:target action:@selector(press:)];button.frame=NSMakeRect(31,33,210,70);[view addSubview:button];item.view=view;[menu addItem:item];status.menu=menu;Class cls=NSClassFromString(@"MineStatusCustomRow");CHECK(cls);id row=[[cls alloc]initWithOwner:status item:item title:@""];
NSDictionary *a=[row snapshot],*b=[row snapshot];CHECK(a==b&&view.draws==1&&[a[@"scale"]intValue]==2&&[[a[@"pixels"]description]length]>0);view.color=1;[view setNeedsDisplay:YES];NSDictionary *c=[row snapshot];CHECK(view.draws==2&&![a[@"pixels"]isEqual:c[@"pixels"]]);view.again=YES;[view setNeedsDisplay:YES];[row snapshot];CHECK(view.draws==3&&[row window].viewsNeedDisplay);[row snapshot];CHECK(view.draws==4&&![row window].viewsNeedDisplay);view.throwOnce=YES;[view setNeedsDisplay:YES];BOOL threw=NO;@try{[row snapshot];}@catch(NSException *e){threw=[e.reason isEqual:@"authored draw failure"];}CHECK(threw&&[row window].viewsNeedDisplay);[row snapshot];CHECK(view.draws==6&&! [row window].viewsNeedDisplay);
struct mine_window_event e={0};e.kind=MINE_WIN_RESIZE;e.width=301;e.height=70;[row receiveInput:&e];CHECK(NSWidth(view.frame)==251&&[[row snapshot][@"width"]intValue]==251);e.kind=MINE_WIN_BUTTON;e.x=65;e.y=30;e.pressed=1;[row receiveInput:&e];e.pressed=0;[row receiveInput:&e];CHECK(clicks==1);button.enabled=NO;e.pressed=1;[row receiveInput:&e];e.pressed=0;[row receiveInput:&e];CHECK(clicks==1);button.enabled=YES;e.pressed=1;[row receiveInput:&e];e.x=800;e.y=800;e.kind=MINE_WIN_MOTION;[row receiveInput:&e];e.kind=MINE_WIN_BUTTON;e.pressed=0;[row receiveInput:&e];CHECK(clicks==1);e.kind=MINE_WIN_KEY;e.pressed=1;e.code=0;e.characters[0]='a';e.plain[0]='a';[row receiveInput:&e];CHECK(keys==0);[row close];CHECK(view.superview==parent&&NSEqualRects(view.frame,frame)&&NSEqualRects(view.bounds,bounds));[row release];view.autoresizingMask=NSViewWidthSizable;row=[[cls alloc]initWithOwner:status item:item title:@""];e.kind=MINE_WIN_RESIZE;e.width=301;e.height=70;[row receiveInput:&e];CHECK(NSWidth(view.frame)==301&&[[row snapshot][@"width"]intValue]==301);[row close];CHECK(view.superview==parent&&NSEqualRects(view.frame,frame)&&NSEqualRects(view.bounds,bounds));[row release];[NSStatusBar.systemStatusBar removeStatusItem:status];[status release];[item release];[menu release];[view release];[parent release];[target release];puts("custom-row:cache dirty-during-draw exception-retry scaled-flipped-input capture disabled no-view-key fixed-flex-width hierarchy");return 0;}}
