/* SPDX-License-Identifier: MIT -- authored and run against native macOS 26.6.2.
 * Expected metrics derive from the independent 154-state public oracle.
 * Initial frame is explicit, excluding platform window cascade placement. */
#import <AppKit/AppKit.h>
#include <stdio.h>
#include <stdlib.h>
#include <math.h>
#define CHECK(x) do{if(!(x)){fprintf(stderr,"toolbar-semantics:%d:%s\n",__LINE__,#x);exit(1);}}while(0)
@interface MetricsDelegate:NSObject<NSToolbarDelegate>
@property NSInteger kind;@property CGFloat dimension;@property NSSize minimum,maximum;
@end
@implementation MetricsDelegate
- (NSArray *)toolbarDefaultItemIdentifiers:(NSToolbar *)t{return _kind==0?@[]:@[@"item"];}
- (NSArray *)toolbarAllowedItemIdentifiers:(NSToolbar *)t{return [self toolbarDefaultItemIdentifiers:t];}
- (NSToolbarItem *)toolbar:(NSToolbar *)t itemForItemIdentifier:(NSString *)ident willBeInsertedIntoToolbar:(BOOL)b{
 NSToolbarItem *i=[[[NSToolbarItem alloc]initWithItemIdentifier:ident]autorelease];i.label=@"General";
 if(_kind==2)i.image=[[[NSImage alloc]initWithSize:NSMakeSize(_dimension,_dimension)]autorelease];
 if(_kind==3){i.view=[[[NSView alloc]initWithFrame:NSMakeRect(0,0,40,_dimension)]autorelease];i.minSize=_minimum;i.maxSize=_maximum;}
 return i;
}
@end
static NSToolbar *toolbar(MetricsDelegate *d){static NSUInteger count;NSToolbar *t=[[NSToolbar alloc]initWithIdentifier:[NSString stringWithFormat:@"authored-native-toolbar-%lu",(unsigned long)++count]];t.autosavesConfiguration=NO;t.delegate=d;t.displayMode=NSToolbarDisplayModeIconAndLabel;t.sizeMode=NSToolbarSizeModeRegular;return t;}
static NSRect savedFrame(NSWindow *w){double x,y,a,b;CHECK(sscanf(w.stringWithSavedFrame.UTF8String,"%lf %lf %lf %lf",&x,&y,&a,&b)==4);return NSMakeRect(x,y,a,b);}
static NSWindow *window(NSUInteger style){NSWindow *w=[[NSWindow alloc]initWithContentRect:NSMakeRect(0,0,600,200)styleMask:style backing:NSBackingStoreBuffered defer:YES];w.releasedWhenClosed=NO;[w setFrame:NSMakeRect(10,300,600,228)display:NO];return w;}
int main(void){@autoreleasepool{
 [NSApplication sharedApplication];
 for(NSInteger c=0;c<14;c++){
  MetricsDelegate *d=[MetricsDelegate new];d.kind=c==0?0:c==1?1:c<10?2:3;CGFloat dimensions[]={0,0,8,16,24,32,48,64,128,256,16,32,64,64};d.dimension=dimensions[c];if(c==13){d.minimum=NSMakeSize(20,24);d.maximum=NSMakeSize(60,32);}
  NSWindow *w=window(NSWindowStyleMaskTitled|NSWindowStyleMaskResizable);NSToolbar *t=toolbar(d);w.toolbar=t;
  for(NSUInteger mode=1;mode<=3;mode++)for(NSUInteger size=1;size<=2;size++){
   t.displayMode=mode;t.sizeMode=size;CGFloat base=c==0?16:c==1?(size==2?30:38):c<10?(size==2?24:28):(c==13?24:d.dimension)+6;CGFloat height=base+((c!=0&&mode==1)?14:0);
   CHECK(NSEqualSizes(w.frame.size,NSMakeSize(600,228+height)));CHECK(NSEqualSizes(w.contentView.frame.size,NSMakeSize(600,200)));CHECK(NSEqualSizes(w.contentLayoutRect.size,NSMakeSize(600,200)));CHECK(fabs(NSMaxY(w.frame)-528)<.001);CHECK(NSEqualRects(savedFrame(w),NSMakeRect(10,300,600,228)));
  }
  NSString *descriptor=[[w stringWithSavedFrame]copy];NSRect frame=w.frame;[w setFrame:NSMakeRect(50,100,620,350)display:NO];[w setFrameFromString:descriptor];CHECK(NSEqualRects(w.frame,frame));
  t.visible=NO;CHECK(NSEqualRects(w.frame,NSMakeRect(10,300,600,228)));t.visible=YES;CHECK(NSEqualRects(w.frame,frame));w.toolbar=nil;CHECK(NSEqualRects(w.frame,NSMakeRect(10,300,600,228)));[w setFrameFromString:descriptor];w.toolbar=t;CHECK(NSEqualRects(w.frame,frame));
  [descriptor release];[w close];[t release];[w release];[d release];
 }
 MetricsDelegate *d=[MetricsDelegate new];d.kind=2;d.dimension=24;NSWindow *w=window(NSWindowStyleMaskTitled|NSWindowStyleMaskResizable|NSWindowStyleMaskFullSizeContentView);NSToolbar *t=toolbar(d);w.toolbar=t;CHECK(NSEqualRects(w.frame,NSMakeRect(10,300,600,228)));CHECK(NSEqualRects(savedFrame(w),w.frame));CHECK(NSEqualSizes(w.contentView.frame.size,NSMakeSize(600,228)));CHECK(NSEqualSizes(w.contentLayoutRect.size,NSMakeSize(600,158)));[w setContentSize:NSMakeSize(620,240)];CHECK(NSMaxY(w.frame)==528);[w close];[t release];[w release];[d release];
 puts("toolbar-native-semantics:empty image absent-image custom metrics top-edge descriptor restore visibility fullsize");return 0;
}}
