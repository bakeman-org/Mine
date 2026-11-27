/* SPDX-License-Identifier: MIT -- geometry measured through native public NSTabView APIs. */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
#include <math.h>
#include <stdint.h>
@interface NSGraphicsContext (TabGeometryCanvas)
+ (instancetype)mineContextWithPixels:(uint32_t *)pixels width:(NSUInteger)width height:(NSUInteger)height;
@end
static BOOL near(CGFloat a,CGFloat b) { return fabs(a-b)<1e-7; }
int main(void) { @autoreleasepool {
    NSTabView *tabs=[[[NSTabView alloc] initWithFrame:NSMakeRect(0,0,576,278)] autorelease];
    tabs.font=[NSFont systemFontOfSize:13];
    for(NSString *name in @[@"File",@"Disc",@"Network",@"Capture"]) {
        NSTabViewItem *item=[[[NSTabViewItem alloc] initWithIdentifier:name] autorelease];
        item.label=name;[tabs addTabViewItem:item];
    }
    CHECK(tabs.isFlipped && tabs.drawsBackground && tabs.allowsTruncatedLabels);
    const NSRect expected[]={{{10,33},{556,232}},{{32,7},{534,258}},{{10,7},{556,240}},
        {{10,7},{535,258}},{{10,7},{556,258}},{{1,1},{574,276}},{{0,0},{576,278}}};
    for(NSUInteger style=0;style<7;++style) {
        tabs.tabViewType=style;[tabs layout];
        CHECK(NSEqualRects(tabs.contentRect,expected[style]));
        CHECK(NSEqualRects(tabs.selectedTabViewItem.view.frame,expected[style]));
    }
    tabs.tabViewType=NSTopTabsBezelBorder;
    NSEdgeInsets insets=tabs.alignmentRectInsets;
    CHECK(insets.top==6 && insets.left==7 && insets.bottom==10 && insets.right==7);
    CHECK(NSEqualRects([tabs alignmentRectForFrame:tabs.frame],NSMakeRect(7,10,562,262)));
    CHECK(![tabs tabViewItemAtPoint:NSMakePoint(5,5)]);
    NSInteger left=-1,right=-1;
    for(NSInteger x=0;x<576;++x)if([tabs tabViewItemAtPoint:NSMakePoint(x+.5,17)]) {
        if(left<0)left=x;right=x;
    }
    CHECK(left>0 && right<575 && labs(left+right-575)<=1);
    tabs.controlSize=NSControlSizeSmall;CHECK(near(tabs.contentRect.origin.y,29) && near(tabs.contentRect.size.height,236));
    tabs.controlSize=NSControlSizeMini;CHECK(near(tabs.contentRect.origin.y,28) && near(tabs.contentRect.size.height,237));
    CHECK(tabs.alignmentRectInsets.top==2 && tabs.alignmentRectInsets.bottom==10);
    tabs.tabViewType=NSLeftTabsBezelBorder;CHECK(tabs.alignmentRectInsets.left==2 && tabs.alignmentRectInsets.right==7);
    tabs.tabViewType=NSBottomTabsBezelBorder;CHECK(tabs.alignmentRectInsets.top==4 && tabs.alignmentRectInsets.bottom==2);
    tabs.tabViewType=NSRightTabsBezelBorder;CHECK(tabs.alignmentRectInsets.left==7 && tabs.alignmentRectInsets.right==2);
    tabs.tabViewType=NSNoTabsBezelBorder;CHECK(tabs.alignmentRectInsets.left==3 && tabs.alignmentRectInsets.bottom==4);
    tabs.tabViewType=NSNoTabsLineBorder;CHECK(!tabs.alignmentRectInsets.top && !tabs.alignmentRectInsets.left);
    tabs.tabViewType=NSTopTabsBezelBorder;
    tabs.controlSize=NSControlSizeRegular;
    uint32_t *pixels=calloc(576*278,sizeof(*pixels));CHECK(pixels);
    for(NSUInteger i=0;i<576*278;++i)pixels[i]=UINT32_C(0xffabcdef);
    NSGraphicsContext *context=[NSGraphicsContext mineContextWithPixels:pixels width:576 height:278];
    [NSGraphicsContext saveGraphicsState];[NSGraphicsContext setCurrentContext:context];
    tabs.tabViewType=NSNoTabsNoBorder;[tabs drawRect:tabs.bounds];
    for(NSUInteger i=0;i<576*278;++i)CHECK(pixels[i]==UINT32_C(0xffabcdef));
    tabs.tabViewType=NSTopTabsBezelBorder;[tabs drawRect:tabs.bounds];
    CHECK(pixels[0]==UINT32_C(0xffabcdef));
    CHECK(pixels[150*576+50]!=UINT32_C(0xffabcdef));
    [NSGraphicsContext restoreGraphicsState];
    NSView *root=[[[NSView alloc] initWithFrame:NSMakeRect(0,0,576,278)] autorelease];
    [root addSubview:tabs];[tabs layout];
    NSRect target=tabs.selectedTabViewItem.view.frame;target.size.width+=3e-8;
    tabs.selectedTabViewItem.view.frame=target;root.needsLayout=NO;[tabs layout];
    CHECK(!root.needsLayout);
} puts("tab-geometry:native bezel insets centered hit regions sizes transparent borderless and stable layout");return 0; }
