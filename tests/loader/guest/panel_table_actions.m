/* SPDX-License-Identifier: MIT -- input-to-action and selection regressions. */
#import <AppKit/AppKit.h>
#include <stdio.h>
#include <stdlib.h>
@interface NSSavePanel (MinePanelTest)
- (void)minePrepare;
- (void)mineGoToFolder:(id)sender;
@end
@interface NavPanel:NSSavePanel { @public int saves,navigations; }
@end
@implementation NavPanel
- (void)ok:(id)sender { saves++; }
- (void)mineGoToFolder:(id)sender { navigations++;[super mineGoToFolder:sender]; }
@end
@interface TableModel:NSObject<NSTableViewDataSource,NSTableViewDelegate> {
@public NSInteger count,blockedRow;int selectionChecks,rowChecks,changes;BOOL veto;
}
@end
@implementation TableModel
- (NSInteger)numberOfRowsInTableView:(NSTableView *)table{return count;}
- (BOOL)selectionShouldChangeInTableView:(NSTableView *)table{selectionChecks++;return !veto;}
- (BOOL)tableView:(NSTableView *)table shouldSelectRow:(NSInteger)row{rowChecks++;return row!=blockedRow;}
- (void)tableViewSelectionDidChange:(NSNotification *)note{changes++;}
@end
@interface TableCoder:NSCoder
+ (instancetype)flags:(NSUInteger)flags present:(BOOL)present;
@property NSUInteger flags;
@property BOOL present;
@end
@implementation TableCoder
+ (instancetype)flags:(NSUInteger)flags present:(BOOL)present{TableCoder *c=[[[self alloc]init]autorelease];c.flags=flags;c.present=present;return c;}
- (BOOL)containsValueForKey:(NSString *)key{return self.present&&[key isEqual:@"NSTvFlags"];}
- (id)decodeObjectForKey:(NSString *)key{return nil;}
- (NSInteger)decodeIntegerForKey:(NSString *)key{return self.flags;}
- (NSSize)decodeSizeForKey:(NSString *)key{return [key isEqual:@"NSFrameSize"] ? NSMakeSize(200,100) : NSZeroSize;}
@end
static int checks;
#define CHECK(v) do{checks++;if(!(v)){fprintf(stderr,"panel/table check%d line%d: %s\n",checks,__LINE__,#v);return 1;}}while(0)
static NSTextField *location(NSView *view){
 for(NSView *v in view.subviews){if([v isKindOfClass:NSTextField.class] && [(NSTextField *)v action]==@selector(mineGoToFolder:))return(id)v;NSTextField *found=location(v);if(found)return found;}return nil;
}
int main(void){@autoreleasepool{
 [NSApplication sharedApplication];char directory[]="/tmp/mine-panel-actions-XXXXXX";CHECK(mkdtemp(directory));NSString *base=[NSString stringWithUTF8String:directory],*from=[base stringByAppendingPathComponent:@"from"],*target=[base stringByAppendingPathComponent:@"target"];NSFileManager *fm=NSFileManager.defaultManager;CHECK([fm createDirectoryAtPath:from withIntermediateDirectories:NO attributes:nil error:NULL]);CHECK([fm createDirectoryAtPath:target withIntermediateDirectories:NO attributes:nil error:NULL]);
 NavPanel *panel=[[[NavPanel alloc]init]autorelease];panel.directoryURL=[NSURL fileURLWithPath:from isDirectory:YES];panel.nameFieldStringValue=@"kept.xspf";[panel minePrepare];
 NSTextField *field=location(panel.contentView);CHECK(field);CHECK([panel makeFirstResponder:field]);NSText *editor=field.currentEditor;CHECK(editor&&panel.firstResponder==editor);editor.string=target;
 NSEvent *event=[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:panel.windowNumber context:nil characters:@"\r" charactersIgnoringModifiers:@"\r" isARepeat:NO keyCode:36];
 CHECK([panel performKeyEquivalent:event]);CHECK(panel->saves==0&&panel->navigations==1);CHECK([panel.directoryURL.path isEqual:target]);CHECK([panel.nameFieldStringValue isEqual:@"kept.xspf"]);CHECK(panel.URL==nil);
 CHECK([panel performKeyEquivalent:event]);CHECK(panel->saves==1&&panel->navigations==1);
 [panel cancel:nil];[panel close];
 TableModel *model=[[[TableModel alloc]init]autorelease];model->count=4;model->blockedRow=-1;NSTableView *table=[[[NSTableView alloc]initWithFrame:NSMakeRect(0,0,200,100)]autorelease];table.dataSource=model;table.delegate=model;table.allowsEmptySelection=YES;table.allowsMultipleSelection=YES;[table reloadData];
 [table selectAll:nil];CHECK(table.selectedRowIndexes.count==4);CHECK(model->selectionChecks==1&&model->rowChecks==4&&model->changes==1);CHECK(table.needsDisplay);
 [table selectAll:nil];CHECK(model->changes==1);
 [table deselectAll:nil];model->blockedRow=2;[table selectAll:nil];CHECK(table.selectedRowIndexes.count==3&&![table isRowSelected:2]);
 NSIndexSet *before=[[table.selectedRowIndexes copy]autorelease];model->veto=YES;int old=model->rowChecks;[table selectAll:nil];CHECK([table.selectedRowIndexes isEqualToIndexSet:before]&&model->rowChecks==old);
 model->veto=NO;table.allowsMultipleSelection=NO;old=model->selectionChecks;[table selectAll:nil];CHECK(model->selectionChecks==old);
 table.allowsMultipleSelection=YES;model->count=0;[table reloadData];[table selectAll:nil];CHECK(table.selectedRowIndexes.count==0);
 NSOutlineView *outline=[[[NSOutlineView alloc]initWithFrame:NSZeroRect]autorelease];outline.allowsMultipleSelection=YES;[outline selectAll:nil];CHECK(outline.selectedRowIndexes.count==0);
 for(unsigned mask=0;mask<8;mask++){
   NSUInteger flags=((mask&1)?1UL<<27:0)|((mask&2)?1UL<<28:0)|((mask&4)?1UL<<23:0);
   NSTableView *decoded=[[[NSTableView alloc]initWithCoder:[TableCoder flags:flags present:YES]]autorelease];
   CHECK(decoded.allowsMultipleSelection==((mask&1)!=0));CHECK(decoded.allowsEmptySelection==((mask&2)!=0));CHECK(decoded.usesAlternatingRowBackgroundColors==((mask&4)!=0));
   model->count=4;model->blockedRow=-1;decoded.dataSource=model;[decoded reloadData];[decoded selectAll:nil];CHECK(decoded.selectedRowIndexes.count==((mask&1)?4:0));
 }
 NSTableView *defaults=[[[NSTableView alloc]initWithCoder:[TableCoder flags:0 present:NO]]autorelease];CHECK(!defaults.allowsMultipleSelection&&defaults.allowsEmptySelection&&!defaults.usesAlternatingRowBackgroundColors);
 CHECK([fm removeItemAtPath:base error:NULL]);
 printf("panel-table-actions:%d checks location Return commits/navigates before default Save; row selection action/filter/veto/notification/outline and archived flags passed\n",checks);
 }return 0;}
