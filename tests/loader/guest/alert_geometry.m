/* SPDX-License-Identifier: MIT -- independent public AppKit regression. */
#import <AppKit/AppKit.h>
#include <stdio.h>
#include <stdlib.h>
#define CHECK(c) do{if(!(c)){fprintf(stderr,"alert-geometry:%d:%s\n",__LINE__,#c);abort();}}while(0)
static void zeroInsets(NSButton *b){NSEdgeInsets i=b.alignmentRectInsets;CHECK(i.top==0&&i.left==0&&i.bottom==0&&i.right==0);}
static void frame(NSButton*b,NSRect expected){CHECK(NSEqualRects(b.frame,expected));CHECK(NSEqualRects([b alignmentRectForFrame:b.frame],b.frame));zeroInsets(b);}
static NSAlert *make(NSString*first,NSString*second){NSAlert*a=[[[NSAlert alloc]init]autorelease];a.messageText=@"Public geometry";[a addButtonWithTitle:first];if(second)[a addButtonWithTitle:second];return a;}
static void stable(NSAlert*a){[a layout];NSRect w=a.window.frame,s=[a.buttons.firstObject superview].frame;NSMutableArray*frames=[NSMutableArray array];for(NSButton*b in a.buttons)[frames addObject:[NSValue valueWithRect:b.frame]];for(int i=0;i<10;i++){[a layout];CHECK(NSEqualRects(a.window.frame,w));CHECK(NSEqualRects(a.buttons.firstObject.superview.frame,s));for(NSUInteger j=0;j<a.buttons.count;j++)CHECK(NSEqualRects([a.buttons[j]frame],[frames[j]rectValue]));}}
int main(){@autoreleasepool{[NSApplication sharedApplication];
 NSButton*generic=[NSButton buttonWithTitle:@"Generic button" target:nil action:NULL];NSRect old=generic.frame;NSEdgeInsets oldInsets=generic.alignmentRectInsets;CHECK(old.size.height==32&&[generic alignmentRectForFrame:old].size.height==22);
 const CGFloat h[]={24,20,16,28},first[]={17,14,12,19},last[]={7,6,4,9};
 for(NSUInteger size=0;size<4;size++){
  NSAlert*a=make(@"Proceed",@"Cancel");NSButton*b=a.buttons.firstObject;b.controlSize=size;b.font=[NSFont systemFontOfSize:13];CHECK(b.cell.cellSize.height==h[size]);CHECK(b.firstBaselineOffsetFromTop==first[size]&&b.lastBaselineOffsetFromBottom==last[size]);zeroInsets(b);[a layout];CHECK(b.controlSize==NSControlSizeLarge&&b.font.pointSize==13&&b.cell.cellSize.height==28);frame(b,NSMakeRect(118,0,110,28));frame(a.buttons[1],NSMakeRect(0,0,110,28));CHECK(NSEqualRects(b.superview.frame,NSMakeRect(16,16,228,28)));stable(a);
 }
 NSAlert*longLabels=make(@"Enable Metadata Retrieval",@"No, Thanks");[longLabels layout];frame(longLabels.buttons[0],NSMakeRect(0,34,228,28));frame(longLabels.buttons[1],NSMakeRect(0,0,228,28));CHECK(NSEqualRects([longLabels.buttons[0]superview].frame,NSMakeRect(16,16,228,62)));stable(longLabels);
 NSAlert*tall=make(@"Readable",nil);NSButton*large=tall.buttons.firstObject;large.font=[NSFont systemFontOfSize:40];[tall layout];CHECK(large.font.pointSize==40&&large.cell.cellSize.height==28);frame(large,NSMakeRect(0,0,228,28));stable(tall);
 CHECK(NSEqualRects(generic.frame,old));NSEdgeInsets now=generic.alignmentRectInsets;CHECK(now.top==oldInsets.top&&now.left==oldInsets.left&&now.bottom==oldInsets.bottom&&now.right==oldInsets.right);
 puts("alert-geometry:public native size-zero-insets baselines footer short-horizontal long-vertical font-preserved layout-idempotent generic-unchanged");return 0;}}
