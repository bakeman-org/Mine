/* SPDX-License-Identifier: MIT -- authored public archive/action regression. */
#import <AppKit/AppKit.h>
#include <stdio.h>
#include <stdlib.h>
static unsigned checks;
#define CHECK(...) do{++checks;if(!(__VA_ARGS__)){fprintf(stderr,"popup-archive:%d %s\n",__LINE__,#__VA_ARGS__);abort();}}while(0)
@interface Owner : NSObject
@property(retain) NSMutableDictionary *outlets;
@property NSInteger actions;
@property(assign) id lastSender;
@end
@implementation Owner
- (instancetype)init {if((self=[super init]))_outlets=[NSMutableDictionary new];return self;}
- (void)setValue:(id)value forUndefinedKey:(NSString *)key {if(value)_outlets[key]=value;}
- (void)outputMethodChanged:(id)sender {_actions++;_lastSender=sender;}
- (void)dealloc {[_outlets release];[super dealloc];}
@end
static id ref(NSUInteger n){return @{@"CF$UID":@(n)};}
static id add(NSMutableArray*o,id value){id uid=ref(o.count);[o addObject:value];return uid;}
static id type(NSMutableArray*o,NSString*name){return add(o,@{@"$classname":name,@"$classes":@[name,@"NSObject"]});}
static NSData *fixture(BOOL pulls,NSInteger mode){
 NSMutableArray*o=[NSMutableArray arrayWithObject:@"$null"];
 id array=type(o,@"NSArray"),menuClass=type(o,@"NSMenu"),itemClass=type(o,@"NSMenuItem"),cellClass=type(o,@"NSPopUpButtonCell");
 id cell=add(o,@{}),menu=add(o,@{});NSMutableArray*items=[NSMutableArray array];
 for(NSString*title in @[@"A",@"B",@"C"])[items addObject:add(o,@{@"$class":itemClass,@"NSTitle":title,@"NSAction":@"_popUpItemAction:",@"NSTarget":cell,@"NSTag":@(10+items.count)})];
 o[[menu[@"CF$UID"]unsignedIntegerValue]]=@{@"$class":menuClass,@"NSTitle":@"Choices",@"NSMenuItems":add(o,@{@"$class":array,@"NS.objects":items})};
 NSMutableDictionary*record=[NSMutableDictionary dictionaryWithDictionary:@{@"$class":cellClass,@"NSContents":@"Old archived caption",@"NSMenu":menu,@"NSPullDown":@(pulls),@"NSCellFlags":@0x00400000U,@"NSCellFlags2":@0x20000U,@"NSButtonFlags":@0x00800000U,@"NSButtonFlags2":@1}];
 if(mode==0){record[@"NSMenuItem"]=items[1];record[@"NSSelectedIndex"]=@2;}
 if(mode==1)record[@"NSSelectedIndex"]=@2;
 if(mode==2){record[@"NSMenuItem"]=ref(0);record[@"NSSelectedIndex"]=@2;}
 if(mode==3)record[@"NSSelectedIndex"]=@-1;
 if(mode>=5){
  record[@"NSUsesItemFromMenu"]=@NO;record[@"NSSelectedIndex"]=@2;
  record[@"NSMenuItem"]=mode==5?add(o,@{@"$class":itemClass,@"NSTitle":@"Independent archived caption"}):mode==6?items[1]:ref(0);
 }
 o[[cell[@"CF$UID"]unsignedIntegerValue]]=record;
 return [NSPropertyListSerialization dataWithPropertyList:@{@"$archiver":@"NSKeyedArchiver",@"$version":@100000,@"$objects":o,@"$top":@{@"cell":cell,@"menu":menu,@"second":items[1]}} format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
}
static NSEvent *key(NSWindow*w,unsigned code){return [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:1 windowNumber:w.windowNumber context:nil characters:@"" charactersIgnoringModifiers:@"" isARepeat:NO keyCode:code];}
static void authored(void){
 for(NSUInteger pullIndex=0;pullIndex<2;pullIndex++)for(NSInteger mode=0;mode<8;mode++){
  BOOL pulls=pullIndex!=0;
  NSKeyedUnarchiver*u=[[[NSKeyedUnarchiver alloc]initForReadingWithData:fixture(pulls,mode)]autorelease];
  NSPopUpButtonCell*c=[u decodeObjectForKey:@"cell"];NSMenu*m=[u decodeObjectForKey:@"menu"];NSMenuItem*second=[u decodeObjectForKey:@"second"];[u finishDecoding];
  CHECK(c.menu==m && c.numberOfItems==3 && c.itemArray[1]==second);CHECK([c.itemTitles isEqual:@[@"A",@"B",@"C"]]);
  CHECK(c.pullsDown==pulls && c.controlSize==NSControlSizeSmall && c.bordered && c.bezeled && c.bezelStyle==NSRoundedBezelStyle);
  NSInteger expected=mode==0?1:mode==1||mode>=5?2:mode==2||mode==3?-1:0;
  CHECK(c.indexOfSelectedItem==expected);CHECK(c.selectedItem==(expected<0?nil:c.itemArray[expected]));
  NSString *title=mode==5?@"Independent archived caption":mode==6?@"B":mode==7?@"":pulls?@"A":expected<0?@"":c.itemArray[expected].title;
  CHECK([c.title isEqual:title]);
  if(mode>=5){
   CHECK(!c.usesItemFromMenu && (mode!=5 || [c indexOfItem:c.menuItem]<0));
   [c selectItemAtIndex:0];[c synchronizeTitleAndSelectedItem];CHECK([c.title isEqual:title]);
   c.title=@"Changed independent archive caption";[c synchronizeTitleAndSelectedItem];
   CHECK([c.menuItem.title isEqual:c.title] && [c.title isEqual:@"Changed independent archive caption"]);
  }
  for(NSMenuItem*item in c.itemArray)CHECK(item.target==c && item.action==@selector(_popUpItemAction:));
  if(mode==0 && !pulls){
   NSWindow*w=[[NSWindow alloc]initWithContentRect:NSMakeRect(0,0,260,180) styleMask:0 backing:NSBackingStoreBuffered defer:YES];w.releasedWhenClosed=NO;
   NSPopUpButton*p=[[[NSPopUpButton alloc]initWithFrame:NSMakeRect(15,70,160,24) pullsDown:NO]autorelease];p.cell=c;[w.contentView addSubview:p];
   Owner*owner=[[[Owner alloc]init]autorelease];p.target=owner;p.action=@selector(outputMethodChanged:);NSUInteger count=w.contentView.subviews.count;
   [p performClick:nil];CHECK(w.contentView.subviews.count==count+1);for(NSMenuItem*item in c.itemArray)CHECK(item.enabled);
   [w sendEvent:key(w,125)];[w sendEvent:key(w,36)];
   CHECK(c.indexOfSelectedItem==2 && [p.title isEqual:@"C"]);CHECK(owner.actions==1 && owner.lastSender==p);CHECK(w.contentView.subviews.count==count);
   [w close];[w release];
  }
 }
}
static void original(NSString*path,NSString*bundle){
 Owner*owner=[[[Owner alloc]init]autorelease];NSNib*nib=[[[NSNib alloc]initWithNibData:[NSData dataWithContentsOfFile:path] bundle:[NSBundle bundleWithPath:bundle]]autorelease];NSArray*top=nil;
 CHECK([nib instantiateWithOwner:owner topLevelObjects:&top]);
 NSDictionary*expected=@{@"muxSelectorPopup":@8,@"streamTypePopup":@4,@"transcodeAudioSelectorPopup":@1,@"transcodeVideoSelectorPopup":@1};
 for(NSString*name in expected){NSPopUpButton*p=owner.outlets[name];CHECK(p && p.numberOfItems==[expected[name]integerValue] && p.indexOfSelectedItem==0 && !p.pullsDown);for(NSMenuItem*item in p.itemArray)CHECK(item.target==p.cell && item.action==@selector(_popUpItemAction:));}
 NSPopUpButton*p=owner.outlets[@"streamTypePopup"];CHECK([p.itemTitles isEqual:@[@"HTTP",@"MMSH",@"UDP",@"RTP"]] && [p.title isEqual:@"HTTP"]);
 p.enabled=YES;NSWindow*w=p.window;CHECK(w && p.target==owner && p.action==@selector(outputMethodChanged:));NSUInteger count=w.contentView.subviews.count;
 [p performClick:nil];CHECK(w.contentView.subviews.count==count+1);for(NSMenuItem*item in p.itemArray)CHECK(item.enabled);
 [w sendEvent:key(w,125)];[w sendEvent:key(w,125)];[w sendEvent:key(w,125)];[w sendEvent:key(w,36)];
 CHECK([p.titleOfSelectedItem isEqual:@"RTP"] && p.indexOfSelectedItem==3 && owner.actions==1 && owner.lastSender==p && w.contentView.subviews.count==count);
 fprintf(stderr,"original-stream-output: Type=%s items=%ld actionCount=%ld sender=original-popup\n",p.title.UTF8String,(long)p.numberOfItems,(long)owner.actions);
 for(id object in top)if([object isKindOfClass:NSWindow.class]){[object setReleasedWhenClosed:NO];[object close];}
}
int main(int argc,char**argv){@try{@autoreleasepool{[NSApplication sharedApplication];authored();if(argc==3)original([NSString stringWithUTF8String:argv[1]],[NSString stringWithUTF8String:argv[2]]);printf("popup-archive:%u checks menu identity selected item legacy index pullsDown flags and tracked action\n",checks);return 0;}}@catch(NSException*e){fprintf(stderr,"exception:%s %s\n",e.name.UTF8String,e.reason.UTF8String);return 2;}}
