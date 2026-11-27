/* SPDX-License-Identifier: MIT -- content-width, visible text and tracking oracle. */
#import <AppKit/AppKit.h>
#import "../../../src/frameworks/AppKit/AppKitPrivate.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
static int checks;
#define CHECK(x) do{checks++;if(!(x)){fprintf(stderr,"segmented-layout:%d %s\n",__LINE__,#x);exit(1);}}while(0)
@interface NSSegmentedCell (GeometryProbe)
- (NSRect)mineSegmentRect:(NSInteger)index in:(NSRect)frame;
@end
@interface FlippedSegments:NSSegmentedControl @end
@implementation FlippedSegments
- (BOOL)isFlipped{return YES;}
@end
@interface Receiver:NSObject {@public NSInteger calls,last;id sender;}
- (void)changed:(NSSegmentedControl *)control;
@end
@implementation Receiver
- (void)changed:(NSSegmentedControl *)control{calls++;last=control.selectedSegment;sender=control;}
@end
static void mouse(NSSegmentedControl *control,NSPoint point,BOOL up){
 NSEvent *event=[NSEvent mouseEventWithType:up?NSEventTypeLeftMouseUp:NSEventTypeLeftMouseDown location:[control convertPoint:point toView:nil] modifierFlags:0 timestamp:0 windowNumber:0 context:nil eventNumber:1 clickCount:1 pressure:1];
 if(up)[control mouseUp:event];else[control mouseDown:event];
}
static CGFloat preferred(NSSegmentedControl *control,NSInteger i){
 CGFloat explicit=[control widthForSegment:i];return explicit>0?explicit:[[control labelForSegment:i]sizeWithAttributes:@{NSFontAttributeName:control.font}].width+14;
}
static NSRect oracleRect(NSSegmentedControl *control,NSInteger target){
 CGFloat total=0;NSInteger automatic=0;for(NSInteger i=0;i<control.segmentCount;i++){total+=preferred(control,i);automatic+=[control widthForSegment:i]<=0;}
 CGFloat extra=automatic && NSWidth(control.bounds)>total?(NSWidth(control.bounds)-total)/automatic:0;NSRect rect=control.bounds;
 for(NSInteger i=0;i<=target;i++){rect.size.width=preferred(control,i)+([control widthForSegment:i]<=0?extra:0);if(i<target)rect.origin.x+=rect.size.width;}return rect;
}
static uint32_t *pixels(NSSegmentedControl *control,NSInteger scale,BOOL reference,NSUInteger width,NSUInteger height){
 uint32_t *result=malloc(width*height*4);for(NSUInteger i=0;i<width*height;i++)result[i]=0xffff00ff;
 NSGraphicsContext *old=[NSGraphicsContext.currentContext retain];NSGraphicsContext *context=[NSGraphicsContext mineContextWithPixels:result width:width height:height backingScale:scale];[NSGraphicsContext setCurrentContext:context];
 if(reference){[context mineSetView:control];[NSColor.lightGrayColor setFill];NSRectFill(control.bounds);NSDictionary *attrs=@{NSFontAttributeName:control.font,NSForegroundColorAttributeName:NSColor.blackColor};for(NSInteger i=0;i<control.segmentCount;i++){NSString *label=[control labelForSegment:i];NSRect rect=oracleRect(control,i);NSSize size=[label sizeWithAttributes:attrs];[label drawAtPoint:NSMakePoint(NSMidX(rect)-size.width/2,NSMidY(rect)-size.height/2) withAttributes:attrs];}}
 else[control mineDrawTreeInContext:context];
 // The private pixels context owns its allocation. Copy before it drains.
 uint32_t *copy=malloc(width*height*4);memcpy(copy,result,width*height*4);[NSGraphicsContext setCurrentContext:old];[old release];return copy;
}
static void imageOracle(NSSegmentedControl *control,NSInteger scale){
 NSUInteger width=(NSUInteger)ceil(NSWidth(control.bounds)+8)*scale,height=32*scale;uint32_t *actual=pixels(control,scale,NO,width,height),*reference=pixels(control,scale,YES,width,height);NSUInteger ink=0,missing=0;
 for(NSUInteger i=0;i<width*height;i++)if(reference[i]==0xff000000){ink++;missing+=actual[i]!=reference[i];}
 if(missing)fprintf(stderr,"text-mask scale=%ld flip=%d width=%g referenceInk=%lu missing=%lu\n",(long)scale,control.flipped,(double)NSWidth(control.bounds),(unsigned long)ink,(unsigned long)missing);
 CHECK(ink>0);CHECK(missing==0);free(actual);free(reference);
}
static void runCase(NSArray *labels,BOOL mixed,NSInteger scale,BOOL flipped,BOOL surplus,BOOL pixelsOnly){
 NSSegmentedControl *control=[[[flipped?FlippedSegments.class:NSSegmentedControl.class alloc]initWithFrame:NSMakeRect(0,0,500,24)]autorelease];control.font=[NSFont systemFontOfSize:13];control.segmentCount=labels.count;control.selectedSegment=-1;
 for(NSUInteger i=0;i<labels.count;i++){[control setLabel:labels[i] forSegment:i];[control setWidth:mixed?(i==0?70:i==2?-1:0):0 forSegment:i];}
 CGFloat natural=0;for(NSInteger i=0;i<control.segmentCount;i++)natural+=preferred(control,i);control.frame=NSMakeRect(0,0,natural+(surplus?30:0),24);
 if(!pixelsOnly){CHECK(fabs(control.intrinsicContentSize.width-natural)<1e-7);Receiver *receiver=[[[Receiver alloc]init]autorelease];control.target=receiver;control.action=@selector(changed:);
  for(NSInteger i=0;i<control.segmentCount;i++){NSRect expected=oracleRect(control,i),actual=[(NSSegmentedCell *)control.cell mineSegmentRect:i in:control.bounds];CHECK(NSEqualRects(actual,expected));if([control widthForSegment:i]>0)CHECK(actual.size.width==[control widthForSegment:i]);else CHECK(actual.size.width>=[[control labelForSegment:i]sizeWithAttributes:@{NSFontAttributeName:control.font}].width+14);
   NSPoint point=NSMakePoint(NSMidX(expected),12);mouse(control,point,NO);mouse(control,point,YES);CHECK(receiver->calls==i+1&&receiver->last==i&&receiver->sender==control);
  }
  control.selectedSegment=-1;
 }
 imageOracle(control,scale);
}
static void changesAndClip(void){
 NSSegmentedControl *control=[[[NSSegmentedControl alloc]initWithFrame:NSMakeRect(0,0,40,24)]autorelease];control.segmentCount=1;[control setLabel:@"Long label beyond a small frame" forSegment:0];control.needsLayout=NO;CGFloat old=control.intrinsicContentSize.width;[control setLabel:@"Even longer label beyond a small frame" forSegment:0];CHECK(control.needsLayout&&control.intrinsicContentSize.width>old);
 control.needsLayout=NO;[control setWidth:123 forSegment:0];CHECK(control.needsLayout&&control.intrinsicContentSize.width==123);control.needsLayout=NO;control.segmentCount=2;CHECK(control.needsLayout&&control.intrinsicContentSize.width>123);
 control.needsLayout=NO;control.font=[NSFont systemFontOfSize:17];CHECK(control.needsLayout);control.needsLayout=NO;[control setTag:7 forSegment:0];[control setEnabled:YES forSegment:0];CHECK(!control.needsLayout);
 control.segmentCount=1;[control setWidth:0 forSegment:0];Receiver *receiver=[[[Receiver alloc]init]autorelease];control.target=receiver;control.action=@selector(changed:);mouse(control,NSMakePoint(10,12),NO);mouse(control,NSMakePoint(45,12),YES);CHECK(receiver->calls==0);
 for(NSInteger scale=1;scale<=2;scale++){NSUInteger width=80*scale,height=32*scale;uint32_t *actual=pixels(control,scale,NO,width,height);NSUInteger painted=0;for(NSUInteger y=0;y<height;y++)for(NSUInteger x=0;x<width;x++){if(x>=40*scale)CHECK(actual[y*width+x]==0xffff00ff);else painted+=actual[y*width+x]!=0xffff00ff;}CHECK(painted>0);free(actual);}
}
int main(int argc,char **argv){@autoreleasepool{[NSApplication sharedApplication];BOOL pixelsOnly=argc>1&&!strcmp(argv[1],"pixels");
 for(NSInteger scale=1;scale<=2;scale++)for(NSInteger flip=0;flip<=1;flip++)for(NSInteger extra=0;extra<=1;extra++){@autoreleasepool{runCase(@[@"I",@"A much longer middle label",@"End"],NO,scale,flip,extra,pixelsOnly);runCase(@[@"Short",@"Wide middle title",@"Z"],YES,scale,flip,extra,pixelsOnly);runCase(@[@"A",@"BBBBBBBBBBBBBBBB",@"CC",@"DDD"],NO,scale,flip,extra,pixelsOnly);}}
 if(!pixelsOnly)changesAndClip();printf("segmented-layout:%d checks preferred content widths explicit mix text pixels tracking and intrinsic invalidation 1x2x\n",checks);
}return 0;}
