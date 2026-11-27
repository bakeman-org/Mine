/* SPDX-License-Identifier: MIT -- authored archive, cells retain identity and work after decoding. */
#import <AppKit/AppKit.h>
#import "../../../src/frameworks/Foundation/MineArchive.h"
#include <stdio.h>
#include <stdlib.h>
#define CHECK(x) do{if(!(x)){fprintf(stderr,"matrix-archive line%d: %s\n",__LINE__,#x);abort();}}while(0)
static id uid(NSUInteger n){return @{@"CF$UID":@(n)};}
@interface Receiver:NSObject
@property NSInteger calls,tag;
- (void)pick:(id)sender;
@end
@implementation Receiver
- (void)pick:(NSMatrix *)sender{_calls++;_tag=sender.selectedCell.tag;}
@end
static NSMatrix *decode(NSUInteger flags,NSInteger row,BOOL selectedObject){
    NSMutableDictionary *matrix=[@{@"$class":uid(1),@"NSFrame":uid(3),@"NSNumRows":@2,@"NSNumCols":@1,@"NSCells":uid(4),@"NSCellClass":uid(11),@"NSCellSize":uid(12),@"NSIntercellSpacing":uid(13),@"NSMatrixFlags":@(flags),@"NSSelectedRow":@(row),@"NSSelectedCol":@0} mutableCopy];
    if(selectedObject)matrix[@"NSSelectedCell"]=uid(7);
    NSArray *objects=@[@"$null",@{@"$classname":@"NSMatrix",@"$classes":@[@"NSMatrix",@"NSControl",@"NSView",@"NSObject"]},matrix,@"{{0, 0}, {130, 93}}",@{@"$class":uid(5),@"NS.objects":@[uid(6),uid(7)]},@{@"$classname":@"NSArray",@"$classes":@[@"NSArray",@"NSObject"]},
      @{@"$class":uid(8),@"NSContents":uid(9),@"NSState":@1,@"NSAuxButtonType":@(NSButtonTypeRadio)},
      @{@"$class":uid(8),@"NSContents":uid(10),@"NSState":@0,@"NSAuxButtonType":@(NSButtonTypeRadio)},
      @{@"$classname":@"NSButtonCell",@"$classes":@[@"NSButtonCell",@"NSCell",@"NSObject"]},@"File",@"Stream",@"NSButtonCell",@"{73, 44}",@"{4, 4}"];
    NSData *data=[NSPropertyListSerialization dataWithPropertyList:@{@"$archiver":@"NSKeyedArchiver",@"$version":@100000,@"$objects":objects,@"$top":@{@"matrix":uid(2),@"first":uid(6),@"last":uid(7)}} format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];CHECK(data);
    NSKeyedUnarchiver *u=[[[NSKeyedUnarchiver alloc]initForReadingWithData:data]autorelease];NSMatrix *m=[u decodeObjectForKey:@"matrix"];
    CHECK(m.numberOfRows==2 && m.numberOfColumns==1 && m.cells.count==2);
    CHECK([u decodeObjectForKey:@"first"]==[m cellAtRow:0 column:0] && [u decodeObjectForKey:@"last"]==[m cellAtRow:1 column:0]);
    CHECK([m cellAtRow:1 column:0].controlView==m && NSEqualSizes(m.cellSize,NSMakeSize(73,44)) && NSEqualSizes(m.intercellSpacing,NSMakeSize(4,4)));
    CHECK(NSEqualRects([m cellFrameAtRow:1 column:0],NSMakeRect(0,48,73,44)));
    [u finishDecoding];[matrix release];[m cellAtRow:0 column:0].tag=10;[m cellAtRow:1 column:0].tag=20;return m;
}
int main(void){@autoreleasepool{
    const NSUInteger bits[]={0x40000000U,0x80000000U,0x20000000U,0};const NSMatrixMode modes[]={NSRadioModeMatrix,NSHighlightModeMatrix,NSListModeMatrix,NSTrackModeMatrix};
    for(unsigned i=0;i<4;i++)for(unsigned allow=0;allow<2;allow++){
        NSMatrix *m=decode(bits[i]|(allow?0x10000000U:0),1,NO);
        CHECK(m.mode==modes[i] && m.allowsEmptySelection==allow && m.selectedRow==1 && m.selectedColumn==0);
        if(i!=2)CHECK([m cellAtRow:0 column:0].state==0 && [m cellAtRow:1 column:0].state==1);
        CHECK([m selectCellWithTag:10] && m.selectedCell==[m cellAtRow:0 column:0]);
    }
    NSMatrix *m=decode(0x44000000U,0,YES);CHECK(m.selectedRow==1 && [m cellAtRow:0 column:0].state==0);
    Receiver *r=[[[Receiver alloc]init]autorelease];m.target=r;m.action=@selector(pick:);
    NSWindow *w=[[[NSWindow alloc]initWithContentRect:NSMakeRect(0,0,130,93) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:YES]autorelease];w.releasedWhenClosed=NO;w.contentView=m;
    NSPoint p=[m convertPoint:NSMakePoint(10,10) toView:nil];
    for(NSEventType type=NSEventTypeLeftMouseDown;type<=NSEventTypeLeftMouseUp;type++){
        NSEvent *e=[NSEvent mouseEventWithType:type location:p modifierFlags:0 timestamp:1 windowNumber:w.windowNumber context:nil eventNumber:1 clickCount:1 pressure:1];[w sendEvent:e];
    }
    CHECK(r.calls==1 && m.selectedRow==0 && r.tag==10);[w close];
    puts("matrix-archive:9 authored archives modes selection identity geometry and radio pointer actions");
}return 0;}
