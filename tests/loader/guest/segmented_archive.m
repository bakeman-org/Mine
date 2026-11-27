/* SPDX-License-Identifier: MIT -- self-contained archive/model/action regression. */
#import <AppKit/AppKit.h>
#include <stdio.h>
#include <stdlib.h>
static int checks;
#define CHECK(...) do{checks++;if(!(__VA_ARGS__)){fprintf(stderr,"segmented-archive:%d %s\n",__LINE__,#__VA_ARGS__);exit(1);}}while(0)
static id ref(NSUInteger n){return @{@"CF$UID":@(n)};}
static id add(NSMutableArray *o,id v){id uid=ref(o.count);[o addObject:v];return uid;}
static id cls(NSMutableArray *o,NSString *name){return add(o,@{@"$classname":name,@"$classes":@[name,@"NSObject"]});}
static NSData *archive(NSInteger mode,NSInteger selected){
 NSMutableArray *o=[NSMutableArray arrayWithObject:@"$null"];id ac=cls(o,@"NSArray"),ic=cls(o,@"NSSegmentItem"),cc=cls(o,@"NSSegmentedCell"),vc=cls(o,@"NSSegmentedControl");NSMutableArray *items=[NSMutableArray array];
 for(NSInteger i=0;i<3;i++)[items addObject:add(o,@{@"$class":ic,@"NSSegmentItemLabel":@[@"Alpha",@"Beta",@"Gamma"][i],@"NSSegmentItemSelected":@(i==0),@"NSSegmentItemDisabled":@(i==1),@"NSSegmentItemTag":@(11*(i+1)),@"NSSegmentItemWidth":@(60),@"NSSegmentItemImageScaling":@0})];
 NSMutableDictionary *cell=[NSMutableDictionary dictionaryWithDictionary:@{@"$class":cc,@"NSSegmentImages":add(o,@{@"$class":ac,@"NS.objects":items}),@"NSTrackingMode":@(mode),@"NSSegmentStyle":@1,@"NSCellFlags":@0,@"NSCellFlags2":@0x20000U}];
 if(selected>=-1)cell[@"NSSelectedSegment"]=@(selected);id c=add(o,cell);id view=add(o,@{@"$class":vc,@"NSFrame":@"{{10, 10}, {180, 24}}",@"NSCell":c,@"NSEnabled":@YES});
 return [NSPropertyListSerialization dataWithPropertyList:@{@"$archiver":@"NSKeyedArchiver",@"$version":@100000,@"$objects":o,@"$top":@{@"control":view,@"cell":c,@"first":items[0]}} format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
}
@interface ActionOwner:NSObject {@public int calls;id last;NSInteger during;}
- (void)changed:(NSSegmentedControl *)sender;
@end
@implementation ActionOwner
- (void)changed:(NSSegmentedControl *)sender{calls++;last=sender;during=sender.selectedSegment;}
@end
static void click(NSSegmentedControl *c,NSInteger i){NSPoint p=[c convertPoint:NSMakePoint(30+i*60,12) toView:nil];for(int up=0;up<2;up++){NSEvent *e=[NSEvent mouseEventWithType:up?NSEventTypeLeftMouseUp:NSEventTypeLeftMouseDown location:p modifierFlags:0 timestamp:1 windowNumber:c.window.windowNumber context:nil eventNumber:1 clickCount:1 pressure:1];if(up)[c mouseUp:e];else[c mouseDown:e];}}
int main(void){@try{@autoreleasepool{[NSApplication sharedApplication];
 for(NSInteger mode=0;mode<=2;mode++)for(NSInteger choice=-2;choice<=2;choice++)if(choice<0||choice==2){@autoreleasepool{
  NSKeyedUnarchiver *u=[[[NSKeyedUnarchiver alloc]initForReadingWithData:archive(mode,choice)]autorelease];NSSegmentedControl *c=[u decodeObjectForKey:@"control"];NSSegmentedCell *cell=[u decodeObjectForKey:@"cell"];[u finishDecoding];
  CHECK(c.cell==cell&&c.segmentCount==3&&cell.controlView==c);CHECK(c.trackingMode==mode&&c.segmentStyle==NSSegmentStyleRounded&&c.controlSize==NSControlSizeSmall);
  for(NSInteger i=0;i<3;i++){CHECK([[c labelForSegment:i]isEqual:@[@"Alpha",@"Beta",@"Gamma"][i]]);CHECK([c tagForSegment:i]==11*(i+1)&&[c widthForSegment:i]==60);CHECK([c isEnabledForSegment:i]==(i!=1));}
  CHECK(c.selectedSegment==(choice==-2?0:choice));[c setLabel:@"Updated third" forSegment:2];CHECK([[c labelForSegment:2]isEqual:@"Updated third"]);
  NSSegmentedCell *copy=[[cell copy]autorelease];CHECK(copy!=cell&&copy.segmentCount==3&&copy.trackingMode==mode&&copy.selectedSegment==cell.selectedSegment);[copy setLabel:@"Copy only" forSegment:0];CHECK([[cell labelForSegment:0]isEqual:@"Alpha"]);[copy setTag:99 forSegment:2];CHECK([cell tagForSegment:2]==33);
  NSWindow *w=[[NSWindow alloc]initWithContentRect:NSMakeRect(0,0,220,70) styleMask:0 backing:NSBackingStoreBuffered defer:YES];w.releasedWhenClosed=NO;[w.contentView addSubview:c];ActionOwner *owner=[[[ActionOwner alloc]init]autorelease];c.target=owner;c.action=@selector(changed:);c.selectedSegment=-1;c.selectedSegment=0;click(c,1);CHECK(owner->calls==0);click(c,2);if(owner->calls!=1||owner->last!=c||owner->during!=2)fprintf(stderr,"mode=%ld choice=%ld calls=%d during=%ld selected=%ld enabled=%d frame=%s bounds=%s\n",(long)mode,(long)choice,owner->calls,(long)owner->during,(long)c.selectedSegment,c.enabled,NSStringFromRect(c.frame).UTF8String,NSStringFromRect(c.bounds).UTF8String);CHECK(owner->calls==1&&owner->last==c&&owner->during==2);CHECK(c.selectedSegment==(mode==NSSegmentSwitchTrackingMomentary?-1:2));
  [w close];[w release];
 }}
 printf("segmented-archive:%d checks labels width tag enabled selection tracking style copy and real control actions\n",checks);return 0;}}@catch(NSException *e){fprintf(stderr,"exception:%s %s\n",e.name.UTF8String,e.reason.UTF8String);return 2;}}
