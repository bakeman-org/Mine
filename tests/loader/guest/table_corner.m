/* SPDX-License-Identifier: MIT -- table auxiliary corner identity and scroll tiling. */
#import <AppKit/AppKit.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#define CHECK(v) do{if(!(v)){fprintf(stderr,"table-corner:%d:%s\n",__LINE__,#v);abort();}}while(0)
@interface NSGraphicsContext (CornerPixels)
+ (instancetype)mineContextWithPixels:(uint32_t *)pixels width:(NSUInteger)width height:(NSUInteger)height backingScale:(CGFloat)scale;
@end
@interface NSKeyedUnarchiver (CornerReference)
- (id)mineDecodeReference:(id)ref;
@end
@interface FlippedCornerScroll : NSScrollView @end
@implementation FlippedCornerScroll
- (BOOL)isFlipped{return YES;}
@end
@interface UnflippedCornerScroll : NSScrollView @end
@implementation UnflippedCornerScroll
- (BOOL)isFlipped{return NO;}
@end
@interface CornerLifetime : NSView @end
static NSUInteger destroyed,checks;
@implementation CornerLifetime
- (void)dealloc{++destroyed;[super dealloc];}
@end
static NSDictionary *ref(NSUInteger n){return @{@"CF$UID":@(n)};}
static id add(NSMutableArray *objects,id value){[objects addObject:value];return ref(objects.count-1);}
static id type(NSMutableArray *objects,NSString *name){return add(objects,@{@"$classname":name,@"$classes":@[name,@"NSObject"]});}
static id array(NSMutableArray *objects,id cls,NSArray *values){return add(objects,@{@"$class":cls,@"NS.objects":values});}
static NSData *model(void){
    NSMutableArray *o=[NSMutableArray arrayWithObject:@"$null"];id arrays=type(o,@"NSArray"),scrolls=type(o,@"NSScrollView"),clips=type(o,@"NSClipView"),tables=type(o,@"NSTableView"),headers=type(o,@"NSTableHeaderView"),corners=type(o,@"_NSCornerView"),graphs=type(o,@"NSIBObjectData");
    id corner=add(o,@{@"$class":corners,@"NSFrameSize":@"{15, 20}",@"NSvFlags":@0x80000100U});
    id header=add(o,@{@"$class":headers,@"NSFrameSize":@"{300, 20}"});
    id table=add(o,@{@"$class":tables,@"NSFrameSize":@"{300, 400}",@"NSHeaderView":header,@"NSCornerView":corner});
    id clip=add(o,@{@"$class":clips,@"NSFrameSize":@"{185, 100}",@"NSDocView":table,@"NSSubviews":array(o,arrays,@[table])});
    id scroll=add(o,@{@"$class":scrolls,@"NSFrameSize":@"{200, 120}",@"NSContentView":clip,@"NSCornerView":corner,@"NSsFlags":@0x10,
                       @"NSSubviews":array(o,arrays,@[clip,corner])});
    id graph=add(o,@{@"$class":graphs,@"NSTopLevelObjects":array(o,arrays,@[scroll,corner]),@"NSObjectsKeys":array(o,arrays,@[]),@"NSObjectsValues":array(o,arrays,@[]),@"NSConnections":array(o,arrays,@[])});
    return [NSPropertyListSerialization dataWithPropertyList:@{@"$archiver":@"NSKeyedArchiver",@"$version":@100000,@"$objects":o,@"$top":@{@"IB.objectdata":graph}} format:NSPropertyListXMLFormat_v1_0 options:0 error:NULL];
}
static void pixels(NSView *corner){
    corner.frame=NSMakeRect(0,0,15,20);
    for(NSUInteger scale=1;scale<=2;++scale){
        NSUInteger width=15*scale,height=20*scale,count=width*height;uint32_t *a=calloc(count,4),*b=calloc(count,4);CHECK(a&&b);
        NSGraphicsContext *one=[NSGraphicsContext mineContextWithPixels:a width:width height:height backingScale:scale];
        NSGraphicsContext *two=[NSGraphicsContext mineContextWithPixels:b width:width height:height backingScale:scale];
        [NSGraphicsContext saveGraphicsState];[NSGraphicsContext setCurrentContext:one];[corner drawRect:corner.bounds];
        [NSGraphicsContext setCurrentContext:two];NSTableHeaderCell *cell=[[NSTableHeaderCell alloc]initTextCell:@""];[cell drawWithFrame:corner.bounds inView:corner];[cell release];[NSGraphicsContext restoreGraphicsState];
        CHECK(!memcmp(a,b,count*4));CHECK(a[count/2]&&a[0]);/* Each context owns its supplied bitmap and frees it on deallocation. */++checks;
    }
}
static void tiling(BOOL flipped){
    // Native NSScrollView is flipped; use explicit subclasses to cover both axes.
    NSScrollView *scroll=[[(flipped?FlippedCornerScroll.class:UnflippedCornerScroll.class)alloc]initWithFrame:NSMakeRect(0,0,200,120)];
    NSTableView *table=[[NSTableView alloc]initWithFrame:NSMakeRect(0,0,300,400)];NSView *corner=table.cornerView;
    CHECK(corner&&[NSStringFromClass(corner.class)isEqual:@"MineTableCornerView"]);++checks;
    scroll.documentView=table;scroll.hasVerticalScroller=YES;[scroll tile];
    CHECK(corner.superview==scroll&&!corner.hidden);CHECK(NSEqualRects(corner.frame,NSMakeRect(185,flipped?0:100,15,20)));++checks;
    NSRect content=scroll.contentView.frame;CHECK(content.size.width==185&&content.size.height==100);++checks;
    [scroll.contentView scrollToPoint:NSMakePoint(50,80)];CHECK(NSEqualRects(corner.frame,NSMakeRect(185,flipped?0:100,15,20)));++checks;
    scroll.hasHorizontalScroller=YES;[scroll tile];CHECK(!corner.hidden&&scroll.contentSize.height==85);++checks;
    scroll.scrollerStyle=NSScrollerStyleOverlay;CHECK(corner.hidden&&scroll.contentSize.width==200&&scroll.contentSize.height==100);++checks;
    scroll.scrollerStyle=NSScrollerStyleLegacy;CHECK(!corner.hidden);++checks;
    scroll.hasVerticalScroller=NO;CHECK(corner.hidden);scroll.hasVerticalScroller=YES;CHECK(!corner.hidden);++checks;
    NSTableHeaderView *header=[table.headerView retain];table.headerView=nil;CHECK(corner.hidden&&header.superview==nil);table.headerView=header;[header release];CHECK(!corner.hidden);++checks;
    table.headerView.hidden=YES;[scroll tile];CHECK(corner.hidden);table.headerView.hidden=NO;[scroll tile];CHECK(!corner.hidden);++checks;
    CornerLifetime *custom=[[CornerLifetime alloc]initWithFrame:NSZeroRect];[corner retain];table.cornerView=custom;CHECK(custom.superview==scroll&&!custom.hidden&&corner.superview==nil);[corner release];++checks;
    table.cornerView=nil;CHECK(custom.superview==nil);table.cornerView=custom;[custom release];CHECK(table.cornerView.superview==scroll);++checks;
    scroll.autohidesScrollers=YES;table.frame=NSMakeRect(0,0,50,30);[scroll tile];CHECK(table.cornerView.hidden&&scroll.verticalScroller.hidden);++checks;
    table.frame=NSMakeRect(0,0,300,400);[scroll tile];CHECK(!table.cornerView.hidden&&!scroll.verticalScroller.hidden);++checks;
    NSView *plain=[[NSView alloc]initWithFrame:NSMakeRect(0,0,300,400)];scroll.documentView=plain;CHECK(table.cornerView.superview==nil&&table.headerView.superview==nil);[plain release];++checks;
    [table release];[scroll release];
}
int main(int argc,char **argv){@autoreleasepool{
    [NSApplication sharedApplication];tiling(NO);tiling(YES);
    NSUInteger prior=destroyed;
    @autoreleasepool{NSScrollView *s=[[NSScrollView alloc]initWithFrame:NSMakeRect(0,0,200,120)];NSTableView *t=[[NSTableView alloc]initWithFrame:NSMakeRect(0,0,300,400)];CornerLifetime *v=[CornerLifetime new];t.cornerView=v;[v release];s.documentView=t;s.hasVerticalScroller=YES;[t release];[s release];}
    CHECK(destroyed==prior+1);++checks;
    NSNib *nib=[[[NSNib alloc]initWithNibData:model() bundle:nil]autorelease];NSArray *top=nil;CHECK([nib instantiateWithOwner:nil topLevelObjects:&top]&&top.count==2);NSScrollView *scroll=top[0];NSTableView *table=(NSTableView *)scroll.documentView;
    CHECK([table isKindOfClass:NSTableView.class]&&table.cornerView==top[1]&&table.cornerView.superview==scroll&&!table.cornerView.hidden);++checks;pixels(table.cornerView);
    if(argc==2){NSKeyedUnarchiver *u=[[[NSKeyedUnarchiver alloc]initForReadingWithData:[NSData dataWithContentsOfFile:[NSString stringWithUTF8String:argv[1]]]]autorelease];[u setClass:NSClassFromString(@"MineTableCornerView")forClassName:@"_NSCornerView"];NSView *v=[u mineDecodeReference:ref(357)];CHECK([NSStringFromClass(v.class)isEqual:@"MineTableCornerView"]&&NSEqualSizes(v.frame.size,NSMakeSize(15,20))&&v.hidden);++checks;pixels(v);[u finishDecoding];}
    if(getenv("MINE_TEST_DIAGNOSTIC"))printf("table-corner:checks=%lu\n",(unsigned long)checks);
    puts("table-corner:default header drawing archived shared identity legacy overlay hidden replace cleanup");
}return 0;}
