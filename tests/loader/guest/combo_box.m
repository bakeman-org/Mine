/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
#include <string.h>
#include <stdint.h>
#include <math.h>
#include <sys/param.h>
@interface NSGraphicsContext (ComboProbe)
+ (instancetype)mineContextWithPixels:(uint32_t *)pixels width:(NSUInteger)width height:(NSUInteger)height backingScale:(CGFloat)scale;
@end
static NSUInteger ink(NSTextField *field,CGFloat height,NSUInteger scale) {
    @autoreleasepool {
        NSUInteger width=(NSUInteger)ceil(field.bounds.size.width*scale),rows=(NSUInteger)ceil(height*scale),count=0;
        uint32_t *pixels=malloc(width*rows*4);CHECK(pixels);
        for(NSUInteger i=0;i<width*rows;i++)pixels[i]=0xffffffff;
        [NSGraphicsContext saveGraphicsState];
        [NSGraphicsContext setCurrentContext:[NSGraphicsContext mineContextWithPixels:pixels width:width height:rows backingScale:scale]];
        [field.cell drawWithFrame:NSMakeRect(0,0,field.bounds.size.width,height) inView:field];
        for(NSUInteger i=0;i<width*rows;i++)if(pixels[i]!=0xffffffff)count++;
        [NSGraphicsContext restoreGraphicsState];
        return count;
    }
}
static void metrics(void) {
    const CGFloat raw[]={23,19,15,23},aligned[]={20,16,13,20},first[]={15,13,12,15};
    const NSEdgeInsets insets[]={{1,1,2,3},{1,1,2,2},{1,1,1,3},{1,1,2,3}};
    for(NSUInteger size=0;size<4;size++) {
        NSComboBox *combo=[[[NSComboBox alloc] initWithFrame:NSMakeRect(0,0,100,30)] autorelease];
        combo.controlSize=size;combo.font=[NSFont systemFontOfSize:13];
        NSEdgeInsets i=combo.alignmentRectInsets;
        CHECK(i.top==insets[size].top && i.left==insets[size].left && i.bottom==insets[size].bottom && i.right==insets[size].right);
        CHECK(combo.cell.cellSize.height==raw[size] && combo.intrinsicContentSize.height==aligned[size]);
        CHECK(combo.firstBaselineOffsetFromTop==first[size] && combo.lastBaselineOffsetFromBottom==aligned[size]-first[size]);
        CHECK(combo.subviews.firstObject.intrinsicContentSize.height==NSViewNoIntrinsicMetric);
    }
}
@interface ComboOwner : NSObject <NSComboBoxDelegate,NSComboBoxDataSource,NSComboBoxCellDataSource>
@property(retain) NSMutableDictionary *outlets;
@property(retain) NSArray *items;
@property NSInteger actions, changes, changing, opens, closes;
@end
@implementation ComboOwner
- (instancetype)init { if((self=[super init])){_outlets=[NSMutableDictionary new];_items=[@[@"One",@"Two",@"Three"] retain];}return self; }
- (void)setValue:(id)value forUndefinedKey:(NSString *)key { if(value)_outlets[key]=value; }
- (id)valueForUndefinedKey:(NSString *)key { return _outlets[key]; }
- (void)pick:(id)sender { _actions++; }
- (void)transcodeInfoChanged:(id)sender { _actions++; }
- (void)comboBoxSelectionDidChange:(NSNotification *)note { _changes++; }
- (void)comboBoxSelectionIsChanging:(NSNotification *)note { _changing++; }
- (void)comboBoxWillPopUp:(NSNotification *)note { _opens++; }
- (void)comboBoxWillDismiss:(NSNotification *)note { _closes++; }
- (NSInteger)numberOfItemsInComboBox:(NSComboBox *)combo { return _items.count; }
- (id)comboBox:(NSComboBox *)combo objectValueForItemAtIndex:(NSInteger)index { return _items[index]; }
- (NSInteger)numberOfItemsInComboBoxCell:(NSComboBoxCell *)cell { return _items.count; }
- (id)comboBoxCell:(NSComboBoxCell *)cell objectValueForItemAtIndex:(NSInteger)index { return _items[index]; }
- (void)dealloc { [_outlets release];[_items release];[super dealloc]; }
@end
static NSEvent *key(NSWindow *window,unsigned code,NSEventModifierFlags flags) {
    return [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:flags timestamp:1
        windowNumber:window.windowNumber context:nil characters:@"" charactersIgnoringModifiers:@"" isARepeat:NO keyCode:code];
}
static void mouse(NSWindow *window,NSView *view,NSPoint local,NSEventType type) {
    NSPoint point=[view convertPoint:local toView:nil];
    [window sendEvent:[NSEvent mouseEventWithType:type location:point modifierFlags:0 timestamp:1
        windowNumber:window.windowNumber context:nil eventNumber:1 clickCount:1 pressure:1]];
}
static id ref(NSUInteger index) { return @{@"CF$UID":@(index)}; }
static void archiveCell(void) {
    NSArray *records=@[@"$null",@{@"$classname":@"NSComboBoxCell",@"$classes":@[@"NSComboBoxCell",@"NSTextFieldCell",@"NSCell",@"NSObject"]},
        @{@"$class":ref(1),@"NSContents":@"draft",@"NSCellFlags":@0x14e00400U,@"NSCellFlags2":@0x20400,
          @"NSHasVerticalScroller":@YES,@"NSVisibleItemCount":@3,@"NSItemHeight":@17,@"NSIntercellSpacing":@"{2, 1}",
          @"NSAutomaticTextCompletionStored":@YES,@"NSPopUpListData":ref(3)},
        @{@"$class":ref(4),@"NS.objects":@[@"Tea",@"Coffee",@"Water"]},
        @{@"$classname":@"NSArray",@"$classes":@[@"NSArray",@"NSObject"]}];
    NSData *data=[NSPropertyListSerialization dataWithPropertyList:@{@"$archiver":@"NSKeyedArchiver",@"$version":@100000,
        @"$objects":records,@"$top":@{@"cell":ref(2)}} format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];CHECK(data);
    NSKeyedUnarchiver *decoder=[[[NSKeyedUnarchiver alloc] initForReadingWithData:data] autorelease];
    NSComboBoxCell *cell=[decoder decodeObjectForKey:@"cell"];[decoder finishDecoding];
    CHECK([cell isKindOfClass:NSComboBoxCell.class] && cell.editable && cell.selectable && cell.controlSize==NSControlSizeSmall);
    CHECK(cell.numberOfItems==3 && cell.numberOfVisibleItems==3 && cell.itemHeight==17 && cell.intercellSpacing.height==1 && cell.completes && cell.hasVerticalScroller);
    CHECK(cell.indexOfSelectedItem==-1 && [cell.stringValue isEqual:@"draft"]);
    [cell selectItemWithObjectValue:@"Coffee"];CHECK(cell.indexOfSelectedItem==1 && [cell.objectValueOfSelectedItem isEqual:@"Coffee"] && [cell.stringValue isEqual:@"Coffee"]);
    NSComboBoxCell *copy=[[cell copy] autorelease];[cell removeAllItems];
    CHECK(copy.numberOfItems==3 && copy.indexOfSelectedItem==1 && copy.numberOfVisibleItems==3 && copy.completes);
    [copy insertItemWithObjectValue:@128 atIndex:0];CHECK(copy.indexOfSelectedItem==2 && [[copy itemObjectValueAtIndex:0] isEqual:@128]);
    [copy removeItemAtIndex:0];CHECK(copy.indexOfSelectedItem==1);
    [copy deselectItemAtIndex:1];CHECK(copy.indexOfSelectedItem==-1 && !copy.objectValueOfSelectedItem);
    ComboOwner *source=[[[ComboOwner alloc] init] autorelease];copy.usesDataSource=YES;copy.dataSource=source;
    CHECK(copy.numberOfItems==3 && [[copy itemObjectValueAtIndex:2] isEqual:@"Three"]);
    [copy selectItemAtIndex:2];CHECK([copy.stringValue isEqual:@"Three"]);
    source.items=@[@"Fresh"];[copy noteNumberOfItemsChanged];CHECK(copy.numberOfItems==1 && copy.indexOfSelectedItem==-1);
}
static void behavior(void) {
    NSWindow *window=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,260,240) styleMask:0 backing:NSBackingStoreBuffered defer:YES];
    window.releasedWhenClosed=NO;
    NSComboBox *combo=[[[NSComboBox alloc] initWithFrame:NSMakeRect(16,160,150,24)] autorelease];
    [window.contentView addSubview:combo];[combo addItemsWithObjectValues:@[@"Tea",@"Coffee",@"Water"]];
    ComboOwner *owner=[[[ComboOwner alloc] init] autorelease];combo.delegate=owner;combo.target=owner;combo.action=@selector(pick:);
    CHECK(combo.numberOfItems==3 && combo.indexOfSelectedItem==-1);
    CHECK([window makeFirstResponder:combo]);NSTextView *editor=(NSTextView *)combo.currentEditor;CHECK(editor && window.firstResponder==editor);
    CHECK(NSMaxX(editor.frame)<=combo.bounds.size.width-18);
    combo.completes=YES;editor.string=@"";[editor insertText:@"Co"];
    CHECK([editor.string isEqual:@"Coffee"] && editor.selectedRange.location==2 && editor.selectedRange.length==4);
    [window sendEvent:key(window,51,0)];CHECK([editor.string isEqual:@"Co"] && editor.selectedRange.length==0);
    combo.completes=NO;editor.string=@"192.168.2.1";[editor insertText:@"0"];
    CHECK([window makeFirstResponder:nil] && [combo.stringValue isEqual:@"0192.168.2.1"] && combo.indexOfSelectedItem==-1);
    CHECK([window makeFirstResponder:combo]);editor=(NSTextView *)combo.currentEditor;
    [window sendEvent:key(window,125,0)];CHECK(combo.indexOfSelectedItem==0 && [combo.stringValue isEqual:@"Tea"] && owner.actions==1);
    [window sendEvent:key(window,125,0)];CHECK(combo.indexOfSelectedItem==1 && [editor.string isEqual:@"Coffee"] && owner.actions==2);
    [window sendEvent:key(window,126,0)];CHECK(combo.indexOfSelectedItem==0 && owner.actions==3);
    [window sendEvent:key(window,125,NSEventModifierFlagOption)];CHECK(owner.opens==1 && window.contentView.subviews.count==2);
    [window sendEvent:key(window,125,0)];[window sendEvent:key(window,36,0)];
    CHECK(combo.indexOfSelectedItem==1 && owner.actions==4 && owner.closes==1 && window.contentView.subviews.count==1);
    [combo performClick:nil];[window sendEvent:key(window,53,0)];CHECK(owner.opens==2 && owner.closes==2 && owner.actions==4);
    owner.items=@[@"One",@"Two",@"Three",@"Four",@"Five",@"Six",@"Seven",@"Eight"];
    combo.dataSource=owner;combo.usesDataSource=YES;combo.numberOfVisibleItems=5;combo.itemHeight=16;combo.intercellSpacing=NSMakeSize(2,1);[combo reloadData];
    CHECK(combo.numberOfItems==8 && [combo.objectValues[2] isEqual:@"Three"]);
    [combo selectItemAtIndex:1];CHECK([combo.stringValue isEqual:@"Two"]);
    // Open through the real arrow hit; then click a row in the tracked overlay.
    mouse(window,combo,NSMakePoint(143,12),NSEventTypeLeftMouseDown);
    CHECK(owner.opens==3 && window.contentView.subviews.count==2);
    NSView *list=window.contentView.subviews.lastObject;NSRect listRect=[[list valueForKey:@"listRect"] rectValue];
    CHECK(listRect.size.height==85);
    [combo scrollItemAtIndexToVisible:7];
    mouse(window,list,NSMakePoint(listRect.origin.x+8,listRect.origin.y+11),NSEventTypeLeftMouseUp);
    CHECK(combo.indexOfSelectedItem==3 && [combo.stringValue isEqual:@"Four"] && owner.actions==5 && owner.closes==3);
    [combo performClick:nil];[combo scrollItemAtIndexToTop:1];list=window.contentView.subviews.lastObject;
    listRect=[[list valueForKey:@"listRect"] rectValue];
    mouse(window,list,NSMakePoint(listRect.origin.x+8,listRect.origin.y+8),NSEventTypeLeftMouseUp);
    CHECK(combo.indexOfSelectedItem==1 && [combo.stringValue isEqual:@"Two"] && owner.actions==6 && owner.closes==4);
    combo.enabled=NO;[combo performClick:nil];CHECK(owner.opens==4);
    combo.enabled=YES;[combo performClick:nil];[window close];CHECK(owner.closes==5 && window.contentView.subviews.count==1);
    CHECK(owner.changes>=6 && owner.changing>=4);
    [window release];
}
static void original(NSString *path,NSString *bundlePath) {
    ComboOwner *owner=[[[ComboOwner alloc] init] autorelease];
    NSNib *nib=[[[NSNib alloc] initWithNibData:[NSData dataWithContentsOfFile:path] bundle:[NSBundle bundleWithPath:bundlePath]] autorelease];
    NSArray *top=nil;CHECK([nib instantiateWithOwner:owner topLevelObjects:&top] && top.count);
    for(NSString *name in @[@"transcodeAudioBitrateComboBox",@"transcodeAudioChannelsComboBox",@"transcodeVideoBitrateComboBox",@"transcodeVideoScaleComboBox"]) {
        NSComboBox *combo=owner.outlets[name];CHECK([combo isKindOfClass:NSComboBox.class] && [combo.cell isKindOfClass:NSComboBoxCell.class]);
        CHECK(combo.numberOfVisibleItems==5 && combo.hasVerticalScroller && combo.controlSize==NSControlSizeSmall && combo.font.pointSize==11 && combo.editable);
        CHECK(combo.target==owner && combo.action==@selector(transcodeInfoChanged:));
        [combo addItemsWithObjectValues:@[@"64",@"128",@"256"]];[combo selectItemWithObjectValue:@"128"];
        CHECK(combo.indexOfSelectedItem==1 && [combo.stringValue isEqual:@"128"]);
        [combo sendAction:combo.action to:combo.target];
    }
    CHECK(owner.actions==4);
    for(id object in top)if([object isKindOfClass:NSWindow.class])[[object contentView] layoutSubtreeIfNeeded];
    NSComboBox *channels=owner.outlets[@"transcodeAudioChannelsComboBox"];
    NSTextField *label=owner.outlets[@"transcodeAudioChannelsLabel"];
    CHECK(channels.frame.size.height==19 && [label.stringValue isEqual:@"Channels"]);
    // The original constraints previously squeezed this label to seven points.
    // Compare all text ink with an unclipped cell at both backing scales.
    for(NSUInteger scale=1;scale<=2;scale++) {
        NSUInteger full=ink(label,MAX(label.frame.size.height,label.cell.cellSize.height),scale);
        CHECK(full>30*scale*scale && ink(label,label.frame.size.height,scale)==full);
    }
}
int main(int argc,char **argv) {
    @try { @autoreleasepool { metrics();archiveCell();behavior();if(argc==3)original([NSString stringWithUTF8String:argv[1]],[NSString stringWithUTF8String:argv[2]]); } }
    @catch(NSException *exception){fprintf(stderr,"%s: %s\n",exception.name.UTF8String,exception.reason.UTF8String);return 1;}
    puts("combo-box:archive items copy datasource editable completion keyboard mouse menu notifications target action");return 0;
}
