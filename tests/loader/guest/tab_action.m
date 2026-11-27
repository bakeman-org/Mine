/* SPDX-License-Identifier: MIT -- public API sender protocol oracle; no shown windows/input. */
#import <AppKit/AppKit.h>
#include <stdio.h>
#include <stdlib.h>
static int checks;
#define CHECK(x) do{checks++;if(!(x)){fprintf(stderr,"tab-action:%d %s\n",__LINE__,#x);exit(1);}}while(0)
@interface NSTabView (PublicTabAction)
- (void)takeSelectedTabViewItemFromSender:(id)sender;
@end
@interface IndexSender:NSObject
@property NSInteger indexOfSelectedItem;
@end
@implementation IndexSender @end
@interface SegmentSender:NSObject
@property NSInteger selectedSegment;
@end
@implementation SegmentSender @end
@interface BothSender:IndexSender
@property NSInteger selectedSegment;
@end
@implementation BothSender @end
@interface TagSender:NSObject
@property NSInteger tag;
@end
@implementation TagSender @end
static void run(NSTabView *tabs,const char *name,id sender){
 static NSInteger sequence;const NSInteger expected[]={2,2,1,2,0,1,0,0,0};
 [tabs selectTabViewItemAtIndex:0];const char *error="";
 @try{[tabs takeSelectedTabViewItemFromSender:sender];}@catch(NSException *e){error=e.name.UTF8String;}
 CHECK(!error[0]);CHECK([tabs indexOfTabViewItem:tabs.selectedTabViewItem]==expected[sequence++]);
}
int main(void){@autoreleasepool{
 [NSApplication sharedApplication];NSTabView *tabs=[[[NSTabView alloc]initWithFrame:NSMakeRect(0,0,180,80)]autorelease];for(NSInteger i=0;i<3;i++){NSTabViewItem *item=[[[NSTabViewItem alloc]initWithIdentifier:@(i)]autorelease];item.label=[NSString stringWithFormat:@"Tab %ld",(long)i];[tabs addTabViewItem:item];}
 NSSegmentedControl *seg=[[[NSSegmentedControl alloc]initWithFrame:NSMakeRect(0,0,180,24)]autorelease];seg.segmentCount=3;for(NSInteger i=0;i<3;i++)[seg setTag:99-i forSegment:i];seg.selectedSegment=2;run(tabs,"real-segment-index2-tags99-98-97",seg);
 NSPopUpButton *popup=[[[NSPopUpButton alloc]initWithFrame:NSMakeRect(0,0,180,24) pullsDown:NO]autorelease];[popup addItemsWithTitles:@[@"A",@"B",@"C"]];for(NSMenuItem *i in popup.itemArray)i.tag=99;[popup selectItemAtIndex:2];run(tabs,"real-popup-index2-tag99",popup);
 NSMatrix *matrix=[[[NSMatrix alloc]initWithFrame:NSMakeRect(0,0,60,90) mode:NSRadioModeMatrix cellClass:NSButtonCell.class numberOfRows:3 numberOfColumns:1]autorelease];for(NSCell *i in matrix.cells)i.tag=99;[matrix selectCellAtRow:1 column:0];run(tabs,"real-matrix-index1-tag99",matrix);
 IndexSender *index=[[[IndexSender alloc]init]autorelease];index.indexOfSelectedItem=2;run(tabs,"index-only2",index);SegmentSender *segment=[[[SegmentSender alloc]init]autorelease];segment.selectedSegment=2;run(tabs,"segment-only2",segment);BothSender *both=[[[BothSender alloc]init]autorelease];both.indexOfSelectedItem=1;both.selectedSegment=2;run(tabs,"both-index1-segment2",both);TagSender *tag=[[[TagSender alloc]init]autorelease];tag.tag=2;run(tabs,"tag-only2",tag);run(tabs,"nil",nil);run(tabs,"object",[[[NSObject alloc]init]autorelease]);

 seg.target=tabs;seg.action=@selector(takeSelectedTabViewItemFromSender:);[tabs selectTabViewItemAtIndex:0];seg.selectedSegment=1;CHECK([NSApp sendAction:seg.action to:seg.target from:seg]);CHECK(tabs.selectedTabViewItem==tabs.tabViewItems[1]);CHECK(tabs.selectedTabViewItem.view.superview==tabs);CHECK([tabs.tabViewItems[0] view].superview==nil);
 printf("tab-action:%d checks native sender priority real action and content switch\n",checks);
}return 0;}
