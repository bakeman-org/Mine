/* SPDX-License-Identifier: MIT -- authored public AppKit geometry regression. */
#import <AppKit/AppKit.h>
#include <stdio.h>
#include <stdlib.h>
#include <math.h>
#define CHECK(x) do{if(!(x)){fprintf(stderr,"box-title:%d %s\n",__LINE__,#x);abort();}}while(0)
static BOOL near(CGFloat a,CGFloat b){return fabs(a-b)<1e-7;}
int main(void){@autoreleasepool{
 NSBox *box=[[[NSBox alloc]initWithFrame:NSMakeRect(0,0,200,100)]autorelease];
 box.contentViewMargins=NSZeroSize;box.titleFont=[NSFont systemFontOfSize:11];box.title=@"Group";
 NSView *child=[[[NSView alloc]initWithFrame:NSMakeRect(10,10,100,20)]autorelease];child.autoresizingMask=NSViewHeightSizable;[box.contentView addSubview:child];
 NSRect solved=NSMakeRect(3,3,194,83);box.contentView.frame=solved;NSRect childFrame=child.frame;
 CGFloat oldWidth=box.titleRect.size.width;
 box.title=@"A longer group heading";[box layoutSubtreeIfNeeded];
 CHECK(NSEqualRects(box.contentView.frame,solved));CHECK(NSEqualRects(child.frame,childFrame));CHECK(box.titleRect.size.width>oldWidth);
 box.titleFont=box.titleFont;[box layoutSubtreeIfNeeded];CHECK(NSEqualRects(box.contentView.frame,solved));CHECK(NSEqualRects(child.frame,childFrame));
 box.title=@"";[box layoutSubtreeIfNeeded];CHECK(NSIsEmptyRect(box.titleRect));CHECK(near(box.contentView.frame.size.height,94));
 box.title=@"Group";[box layoutSubtreeIfNeeded];CHECK(near(box.contentView.frame.size.height,100-6-box.titleRect.size.height-1));
 box.contentView.frame=solved;box.titleFont=[NSFont systemFontOfSize:17];[box layoutSubtreeIfNeeded];
 CHECK(!NSEqualRects(box.contentView.frame,solved));CHECK(near(box.contentView.frame.size.height,100-6-box.titleRect.size.height-1));
 box.frameSize=NSMakeSize(240,130);CHECK(near(box.contentView.frame.size.width,234));CHECK(near(box.contentView.frame.size.height,130-6-box.titleRect.size.height-1));
 box.titlePosition=NSNoTitle;CHECK(NSIsEmptyRect(box.titleRect));CHECK(near(box.contentView.frame.size.height,124));
 puts("box-title:preserve solved content for same-height title/font; empty reserve font-height frame and title-position update geometry");
}return 0;}
