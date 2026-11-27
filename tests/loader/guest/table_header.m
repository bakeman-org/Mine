/* SPDX-License-Identifier: MIT -- authored header tracking/model callback/indicator regression. */
#import <AppKit/AppKit.h>
#import "../../../src/frameworks/AppKit/AppKitPrivate.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
static int checks,releasedImages;
#define CHECK(x) do{checks++;if(!(x)){fprintf(stderr,"table-header:%d %s\n",__LINE__,#x);exit(1);}}while(0)
@interface MarkImage:NSImage @end
@implementation MarkImage
- (void)dealloc{releasedImages++;[super dealloc];}
@end
@interface Rows:NSObject<NSTableViewDataSource,NSTableViewDelegate,NSOutlineViewDataSource,NSOutlineViewDelegate> {
 @public NSMutableArray *items;NSInteger tableCalls,outlineCalls;NSTableColumn *last;BOOL descending;
}
@end
@implementation Rows
- (instancetype)init{if((self=[super init]))items=[@[@"Zebra",@"Alpha",@"Middle"]mutableCopy];return self;}
- (NSInteger)numberOfRowsInTableView:(NSTableView *)table{return items.count;}
- (id)tableView:(NSTableView *)table objectValueForTableColumn:(NSTableColumn *)column row:(NSInteger)row{return items[row];}
- (NSInteger)outlineView:(NSOutlineView *)view numberOfChildrenOfItem:(id)item{return item?0:items.count;}
- (id)outlineView:(NSOutlineView *)view child:(NSInteger)index ofItem:(id)item{return items[index];}
- (BOOL)outlineView:(NSOutlineView *)view isItemExpandable:(id)item{return NO;}
- (id)outlineView:(NSOutlineView *)view objectValueForTableColumn:(NSTableColumn *)column byItem:(id)item{return item;}
- (void)sort:(NSTableView *)view column:(NSTableColumn *)column {
 last=column;BOOL reverse=descending;descending=!descending;
 [items sortUsingComparator:^NSComparisonResult(id a,id b){NSComparisonResult result=[a compare:b];return reverse?-result:result;}];
 [view reloadData];[view setHighlightedTableColumn:column];
}
- (void)tableView:(NSTableView *)view didClickTableColumn:(NSTableColumn *)column{tableCalls++;[self sort:view column:column];}
- (void)outlineView:(NSOutlineView *)view didClickTableColumn:(NSTableColumn *)column{outlineCalls++;[self sort:view column:column];}
- (void)dealloc{[items release];[super dealloc];}
@end
static NSEvent *event(NSTableHeaderView *header,CGFloat x,CGFloat y,BOOL up){return [NSEvent mouseEventWithType:up?NSEventTypeLeftMouseUp:NSEventTypeLeftMouseDown location:[header convertPoint:NSMakePoint(x,y) toView:nil] modifierFlags:0 timestamp:0 windowNumber:header.window.windowNumber context:nil eventNumber:1 clickCount:1 pressure:1];}
static void click(NSTableHeaderView *header,CGFloat down,CGFloat up){[header mouseDown:event(header,down,10,NO)];[header mouseUp:event(header,up,10,YES)];}
static uint32_t *paint(NSTableHeaderView *header,NSUInteger scale){
 NSUInteger width=200*scale,height=20*scale;uint32_t *pixels=calloc(width*height,4);NSGraphicsContext *ctx=[NSGraphicsContext mineContextWithPixels:pixels width:width height:height backingScale:scale];NSGraphicsContext *old=[NSGraphicsContext.currentContext retain];[NSGraphicsContext setCurrentContext:ctx];[header mineDrawTreeInContext:ctx];uint32_t *copy=malloc(width*height*4);memcpy(copy,pixels,width*height*4);[NSGraphicsContext setCurrentContext:old];[old release];return copy;
}
static void checkTable(BOOL outline){
 Rows *rows=[[[Rows alloc]init]autorelease];NSTableView *table=[[[outline?NSOutlineView.class:NSTableView.class alloc]initWithFrame:NSMakeRect(0,0,200,60)]autorelease];
 NSTableColumn *first=[[[NSTableColumn alloc]initWithIdentifier:@"Title"]autorelease],*second=[[[NSTableColumn alloc]initWithIdentifier:@"Other"]autorelease];first.width=80;second.width=120;[table addTableColumn:first];[table addTableColumn:second];table.dataSource=rows;table.delegate=rows;
 if(outline)((NSOutlineView *)table).outlineTableColumn=first;[table reloadData];
 NSTableHeaderView *header=table.headerView;header.frame=NSMakeRect(0,0,200,20);CHECK(header.tableView==table);CHECK([rows->items[0]isEqual:@"Zebra"]);
 click(header,30,30);CHECK(rows->last==first);CHECK([rows->items[0]isEqual:@"Alpha"]);CHECK(outline?rows->outlineCalls==1&&rows->tableCalls==0:rows->tableCalls==1&&rows->outlineCalls==0);CHECK(table.highlightedTableColumn==first);CHECK(!header.mouseDownCanMoveWindow);
 click(header,30,30);CHECK([rows->items[0]isEqual:@"Zebra"]);NSInteger before=rows->tableCalls+rows->outlineCalls;
 click(header,30,110);CHECK(rows->tableCalls+rows->outlineCalls==before);click(header,-1,-1);CHECK(rows->tableCalls+rows->outlineCalls==before);click(header,30,210);CHECK(rows->tableCalls+rows->outlineCalls==before);
 [header mouseDown:event(header,30,10,NO)];[table removeTableColumn:first];[header mouseUp:event(header,30,10,YES)];CHECK(rows->tableCalls+rows->outlineCalls==before);CHECK(table.highlightedTableColumn==nil);[table addTableColumn:first];
 // Columns now [second,first]. Use a real retained bitmap marker, then clear it.
 MarkImage *image=[[MarkImage alloc]initWithSize:NSMakeSize(6,6)];[image lockFocus];[NSColor.redColor setFill];NSRectFill(NSMakeRect(0,0,6,6));[image unlockFocus];NSInteger releases=releasedImages;
 [table setIndicatorImage:image inTableColumn:second];[image release];CHECK(releasedImages==releases);CHECK([table indicatorImageInTableColumn:second]!=nil);CHECK([table indicatorImageInTableColumn:first]==nil);
 header.frame=NSMakeRect(0,0,200,20);table.highlightedTableColumn=nil;
 for(NSUInteger scale=1;scale<=2;scale++){
  uint32_t *normal=paint(header,scale);NSUInteger red=0;for(NSUInteger i=0;i<200*20*scale*scale;i++)red+=normal[i]==0xffff0000;CHECK(red==36*scale*scale);
  table.highlightedTableColumn=second;uint32_t *highlight=paint(header,scale);CHECK(highlight[2*scale*200*scale+3*scale]!=normal[2*scale*200*scale+3*scale]);CHECK(!second.headerCell.highlighted);free(normal);free(highlight);table.highlightedTableColumn=nil;
 }
 [table setIndicatorImage:nil inTableColumn:second];CHECK([table indicatorImageInTableColumn:second]==nil);CHECK(releasedImages==releases+1);
}
static void checkColumnResizing(void){
 NSTableView *table=[[[NSTableView alloc]initWithFrame:NSMakeRect(0,0,200,60)]autorelease];
 NSTableColumn *column=[[[NSTableColumn alloc]initWithIdentifier:@"width"]autorelease];column.width=80;[table addTableColumn:column];
 NSTableHeaderView *header=table.headerView;header.frame=NSMakeRect(0,0,200,20);
 CHECK(column.resizingMask==(NSTableColumnAutoresizingMask|NSTableColumnUserResizingMask));
 column.resizingMask=NSTableColumnAutoresizingMask;
 [header mouseDown:event(header,80,10,NO)];CHECK(header.resizedColumn==-1);
 [header mouseDragged:event(header,100,10,NO)];[header mouseUp:event(header,100,10,YES)];CHECK(column.width==80);
 column.resizingMask=NSTableColumnUserResizingMask;column.maxWidth=95;
 [header mouseDown:event(header,80,10,NO)];CHECK(header.resizedColumn==0);
 [header mouseDragged:event(header,100,10,NO)];CHECK(column.width==95);
 table.allowsColumnResizing=NO;[header mouseUp:event(header,70,10,YES)];CHECK(column.width==95&&header.resizedColumn==-1);
 table.allowsColumnResizing=YES;[header mouseDown:event(header,95,10,NO)];column.resizingMask=NSTableColumnNoResizing;
 [header mouseDragged:event(header,70,10,NO)];[header mouseUp:event(header,70,10,YES)];CHECK(column.width==95);
 column.width=70;CHECK(column.width==70); // The mask controls user/automatic resizing, not explicit width.
}
int main(void){@autoreleasepool{[NSApplication sharedApplication];checkTable(NO);checkTable(YES);checkColumnResizing();printf("table-header:%d checks real column tracking delegate model reorder indicators and highlight pixels 1x2x\n",checks);}return 0;}
