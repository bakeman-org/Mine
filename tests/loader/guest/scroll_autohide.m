/* SPDX-License-Identifier: MIT -- independent scroll tiling contract probe. */
#import <AppKit/AppKit.h>
#include <stdio.h>
#include <math.h>
#include <stdlib.h>

@interface HeaderRows : NSObject <NSTableViewDataSource> @end
@implementation HeaderRows
- (NSInteger)numberOfRowsInTableView:(NSTableView *)table { return 20; }
- (id)tableView:(NSTableView *)table objectValueForTableColumn:(NSTableColumn *)column row:(NSInteger)row { return @"row"; }
@end
@interface FlippedScroll : NSScrollView @end
@implementation FlippedScroll
- (BOOL)isFlipped { return YES; }
@end
typedef struct { NSRect clip, bounds, document; BOOL v, h; } Geometry;
static Geometry state(NSScrollView *s) {
    return (Geometry){s.contentView.frame,s.contentView.bounds,s.documentView.frame,
                      !s.verticalScroller.hidden,!s.horizontalScroller.hidden};
}
static BOOL closeNumber(CGFloat a, CGFloat b) { return fabs(a-b)<.00001; }
static BOOL closeRect(NSRect a, NSRect b) {
    return closeNumber(a.origin.x,b.origin.x) && closeNumber(a.origin.y,b.origin.y) &&
           closeNumber(a.size.width,b.size.width) && closeNumber(a.size.height,b.size.height);
}
static BOOL same(Geometry a, Geometry b) {
    return closeRect(a.clip,b.clip) && closeRect(a.bounds,b.bounds) &&
           closeRect(a.document,b.document) && a.v==b.v && a.h==b.h;
}
static BOOL stable(NSView *root, NSScrollView *s, const char *name, BOOL expectV, BOOL expectH) {
    [s tile];
    Geometry before=state(s);
    BOOL stays=YES;
    for (unsigned i=0;i<8;i++) { [s tile]; if(!same(before,state(s)))stays=NO; }
    [root layoutSubtreeIfNeeded];
    BOOL clean=!root.needsLayout;
    Geometry after=state(s);
    [root layoutSubtreeIfNeeded];
    BOOL layoutStable=same(after,state(s));
    BOOL bars=after.v==expectV && after.h==expectH;
    BOOL ok=stays && clean && layoutStable && bars;
    if(getenv("MINE_SCROLL_VERBOSE"))printf("{\"case\":\"%s\",\"tile_stable\":%d,\"layout_stable\":%d,\"clean\":%d,\"v\":%d,\"h\":%d,\"expected_v\":%d,\"expected_h\":%d,\"clip_w\":%g,\"clip_h\":%g,\"doc_w\":%g,\"doc_h\":%g,\"pass\":%d}\n",
           name,stays,layoutStable,clean,after.v,after.h,expectV,expectH,
           after.bounds.size.width,after.bounds.size.height,after.document.size.width,after.document.size.height,ok);
    return ok;
}
int main(void) {
    const char *names[]={"flexible","fixed","autoresizes_no","overlay","header","nonzero_bounds",
                         "border_flipped","explicit_scrollers_off","no_document","scaled_clip_bounds"};
    BOOL all=YES;
    @autoreleasepool {
        for (unsigned mode=0;mode<10;mode++) {
            NSView *root=[[NSView alloc] initWithFrame:NSMakeRect(0,0,300,200)];
            NSScrollView *s=[[(mode==6 ? FlippedScroll.class : NSScrollView.class) alloc] initWithFrame:root.bounds];
            [root addSubview:s];
            s.borderType=mode==6 ? NSLineBorder : NSNoBorder;
            s.scrollerStyle=mode==3 ? NSScrollerStyleOverlay : NSScrollerStyleLegacy;
            s.hasVerticalScroller=YES; s.hasHorizontalScroller=YES; s.autohidesScrollers=YES;
            if(mode==2)s.contentView.autoresizesSubviews=NO;
            if(mode==5)s.bounds=NSMakeRect(10,20,300,200);
            if(mode==9)s.contentView.bounds=NSMakeRect(0,0,600,400);
            NSView *document=nil;
            if(mode!=8) {
                if(mode==4) document=[[NSTableView alloc] initWithFrame:NSZeroRect];
                else document=[[NSView alloc] initWithFrame:NSZeroRect];
                // Independent input is recorded before document attachment.
                // Fixed/disabled-autoresize/overlay/scaled endpoints have native
                // fixtures; flexible overflow separately retains stability checks.
                BOOL fixed=mode==1 || mode==4 || mode==5 || mode==6;
                document.autoresizingMask=fixed ? NSViewNotSizable : NSViewWidthSizable|NSViewHeightSizable;
                NSSize input=mode==9 ? NSMakeSize(600,411) : fixed ? NSMakeSize(320,240) : NSMakeSize(300,211);
                document.frame=NSMakeRect(mode==5 ? 13 : 0,mode==5 ? 7 : 0,input.width,input.height);
                if(mode==4) {
                    NSTableView *table=(NSTableView *)document;
                    NSTableColumn *column=[[[NSTableColumn alloc] initWithIdentifier:@"column"] autorelease];
                    column.width=320;[table addTableColumn:column];
                    table.dataSource=[[[HeaderRows alloc] init] autorelease];
                    table.rowHeight=20;table.intercellSpacing=NSZeroSize;[table reloadData];
                    all=(table.numberOfRows==20 && table.numberOfColumns==1) && all;
                }
                s.documentView=document;
                if(mode==5)s.contentView.bounds=NSMakeRect(13,7,s.contentView.bounds.size.width,s.contentView.bounds.size.height);
            }
            if(mode==7) { s.hasHorizontalScroller=NO; s.hasVerticalScroller=NO; }
            // Legacy flexible overflow begins with both reserved scrollers;
            // this is the native 136-stage attach fixture, not the alternate
            // full-viewport attach fixture that oscillates internally.
            BOOL v=mode!=7 && mode!=8 && mode!=9;
            BOOL h=mode==0 || mode==1 || mode==2 || mode==4 || mode==5 || mode==6;
            all=stable(root,s,names[mode],v,h) && all;
            if(mode==1) {
                document.frame=NSMakeRect(0,0,100,100);
                all=stable(root,s,"real_content_shrink",NO,NO) && all;
                document.frame=NSMakeRect(0,0,400,300);
                all=stable(root,s,"real_content_grow",YES,YES) && all;
            }
        }
    }
    if(all)puts("scroll-autohide:12 scenarios flexible fixed overlay header scaled-bounds changes and stable layout");
    return all ? 0 : 1;
}
