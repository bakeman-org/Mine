/* SPDX-License-Identifier: MIT -- independent public AppKit spacing/metrics oracle. */
#import <AppKit/AppKit.h>
#include <stdio.h>
#include <math.h>
#include <string.h>
static BOOL emitJSON;
#define printf(...) (emitJSON ? printf(__VA_ARGS__) : 0)
#define puts(...) (emitJSON ? puts(__VA_ARGS__) : 0)
static BOOL failed;
static void require(BOOL ok,const char *what){if(!ok){failed=YES;fprintf(stderr,"open-metrics: %s\n",what);}}
@interface NSObject (NativeArchiver)
+ (NSData *)archivedDataWithRootObject:(id)object;
@end
static void rect(NSRect r){printf("[%.9g,%.9g,%.9g,%.9g]",r.origin.x,r.origin.y,r.size.width,r.size.height);}
static void metric(NSButton *b,const char *phase,int image) {
 NSEdgeInsets i=b.alignmentRectInsets;NSSize n=b.intrinsicContentSize,c=b.cell.cellSize;
 require(NSEqualSizes(n,NSMakeSize(13,13)) && NSEqualSizes(c,NSMakeSize(13,13)),"disclosure intrinsic/cellSize13");
 require(i.top==0 && i.left==0 && i.bottom==0 && i.right==0,"disclosure insets0");
 printf("{\"kind\":\"disclosure\",\"phase\":\"%s\",\"state\":%ld,\"image\":%d,\"position\":%lu,\"font\":%.9g,\"controlSize\":%lu,\"bezel\":%lu,\"buttonTypeSet\":2,\"frame\":",phase,(long)b.state,image,(unsigned long)b.imagePosition,b.font.pointSize,(unsigned long)b.controlSize,(unsigned long)b.bezelStyle);rect(b.frame);
 printf(",\"intrinsic\":[%.9g,%.9g],\"cellSize\":[%.9g,%.9g],\"insets\":[%.9g,%.9g,%.9g,%.9g],\"firstTop\":%.9g,\"lastBottom\":%.9g,\"alignment\":",n.width,n.height,c.width,c.height,i.top,i.left,i.bottom,i.right,b.firstBaselineOffsetFromTop,b.lastBaselineOffsetFromBottom);rect([b alignmentRectForFrame:b.frame]);puts("}");fflush(stdout);
}
static void disclosure(void){
 NSImage *transparent=[NSImage imageWithSize:NSMakeSize(1,1) flipped:NO drawingHandler:^BOOL(NSRect r){(void)r;return YES;}];
 for(int image=0;image<=1;++image)for(int position=0;position<=1;++position)for(int state=0;state<=1;++state){
  NSButton *b=[[[NSButton alloc]initWithFrame:NSMakeRect(20,131,13,13)]autorelease];b.title=@"";b.buttonType=NSButtonTypeToggle;b.bezelStyle=NSDisclosureBezelStyle;b.bordered=YES;b.font=[NSFont systemFontOfSize:13];b.controlSize=NSControlSizeRegular;b.imagePosition=position?NSImageOnly:NSImageAbove;b.imageScaling=NSImageScaleNone;b.image=image?transparent:nil;b.state=state;
  ((NSButtonCell *)b.cell).highlightsBy=NSPushInCellMask|NSContentsCellMask;((NSButtonCell *)b.cell).showsStateBy=NSChangeBackgroundCellMask|NSChangeGrayCellMask;
  metric(b,position?"imageOnly":"originalImageAbove",image);
 }
}
static void spacingDump(NSArray *cs,const char *phase){
 for(NSLayoutConstraint *c in cs)@try{
  require(c.constant==([c.identifier isEqual:@"openTabsFlags0-attr3"]?12:20),"tab top12 other margins20");
  printf("{\"kind\":\"spacing\",\"phase\":\"%s\",\"id\":\"%s\",\"first\":\"%s\",\"firstAttr\":%ld,\"second\":\"%s\",\"secondAttr\":%ld,\"constant\":%.9g,\"priority\":%.9g}\n",phase,c.identifier.UTF8String,[(NSView*)c.firstItem identifier].UTF8String,(long)c.firstAttribute,[(NSView*)c.secondItem identifier].UTF8String,(long)c.secondAttribute,c.constant,c.priority);
 }@catch(NSException *e){printf("{\"kind\":\"spacingError\",\"phase\":\"%s\",\"id\":\"%s\",\"name\":\"%s\"}\n",phase,c.identifier.UTF8String,e.name.UTF8String);}fflush(stdout);
}
static id ref(NSUInteger n){return @{@"CF$UID":@(n)};}
static id add(NSMutableArray *o,id value){id r=ref(o.count);[o addObject:value];return r;}
static id type(NSMutableArray *o,NSString *name){return add(o,@{@"$classname":name,@"$classes":@[name,@"NSObject"]});}
static NSData *model(void){
 NSMutableArray *o=[NSMutableArray arrayWithObject:@"$null"];id view=type(o,@"NSView"),tabs=type(o,@"NSTabView"),array=type(o,@"NSArray"),constraint=type(o,@"NSLayoutConstraint"),space=add(o,@"NSSpace");
 NSMutableDictionary *parent=[@{@"$class":view,@"NSFrameSize":@"{602, 426}",@"NSReuseIdentifierKey":@"root"} mutableCopy];id root=add(o,parent);
 NSMutableArray *children=[NSMutableArray array],*cs=[NSMutableArray array];
 for(NSUInteger kind=0;kind<3;kind++){
  NSString *name=kind==0?@"plain":kind==1?@"openTabsFlags0":@"tabsNoBorder";
  id child=add(o,@{@"$class":kind?tabs:view,@"NSFrame":@"{{13, 142}, {576, 278}}",@"NSReuseIdentifierKey":name,@"NSDoNotTranslateAutoresizingMask":@YES,@"NSTvFlags":kind==2?@6:@0});[children addObject:child];
  NSInteger attrs[]={NSLayoutAttributeTop,NSLayoutAttributeLeading,NSLayoutAttributeTrailing,NSLayoutAttributeBottom};
  for(NSUInteger k=0;k<4;k++)[cs addObject:add(o,@{@"$class":constraint,@"NSFirstItem":k>=2?root:child,@"NSSecondItem":k>=2?child:root,@"NSFirstAttributeV2":@(attrs[k]),@"NSSecondAttributeV2":@(attrs[k]),@"NSSymbolicConstant":space,@"NSIdentifier":[NSString stringWithFormat:@"%@-attr%ld",name,(long)attrs[k]]})];
 }
 parent[@"NSSubviews"]=add(o,@{@"$class":array,@"NS.objects":children});parent[@"NSViewConstraints"]=add(o,@{@"$class":array,@"NS.objects":cs});[parent release];
 id top=add(o,@{@"$class":array,@"NS.objects":@[root]});id graph=add(o,@{@"$class":type(o,@"NSIBObjectData"),@"NSTopLevelObjects":top});
 return [NSPropertyListSerialization dataWithPropertyList:@{@"$archiver":@"NSKeyedArchiver",@"$version":@100000,@"$objects":o,@"$top":@{@"IB.objectdata":graph}} format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
}
static void spacing(void){
 NSNib *nib=[[[NSNib alloc]initWithNibData:model() bundle:nil]autorelease];NSArray *top=nil;
 require([nib instantiateWithOwner:nil topLevelObjects:&top] && top.count==1,"authored symbolic nib instantiated");NSView *root=top[0];NSArray *constraints=root.constraints;
 spacingDump(constraints,"afterUnarchive");[root layoutSubtreeIfNeeded];spacingDump(constraints,"afterLayout");
 for(NSView *v in root.subviews){NSEdgeInsets i=v.alignmentRectInsets;
 BOOL top=[v.identifier isEqual:@"openTabsFlags0"];NSRect frame=top?NSMakeRect(13,10,576,410):NSMakeRect(20,20,562,386),alignment=top?NSMakeRect(20,20,562,394):frame;
 require(NSEqualRects(v.frame,frame) && NSEqualRects([v alignmentRectForFrame:v.frame],alignment),"native alignment and frame geometry");
 require(top?(i.top==6 && i.left==7 && i.bottom==10 && i.right==7):(i.top==0 && i.left==0 && i.bottom==0 && i.right==0),"native tab/plain insets");printf("{\"kind\":\"layout\",\"id\":\"%s\",\"frame\":",v.identifier.UTF8String);rect(v.frame);printf(",\"alignment\":");rect([v alignmentRectForFrame:v.frame]);printf(",\"insets\":[%.9g,%.9g,%.9g,%.9g]}\n",i.top,i.left,i.bottom,i.right);}
 fflush(stdout);
}

int main(int argc,char **argv){emitJSON=argc>1 && !strcmp(argv[1],"json");@autoreleasepool{@try{[NSApplication sharedApplication];[NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];spacing();disclosure();if(!failed && !emitJSON)fprintf(stdout,"open-control-metrics:tab top12 other margins20 native alignment regular disclosure13 empty-title image-state invariance\n");return failed?1:0;}@catch(NSException *e){fprintf(stderr,"%s: %s\n",e.name.UTF8String,e.reason.UTF8String);return 1;}}}
