/* SPDX-License-Identifier: MIT */
#import "AppKitPrivate.h"
#import "../Foundation/FoundationPrivate.h"
#import "MineTextEditing.h"
#import <AppKit/AppKit.h>
#include <sys/param.h>
#include <math.h>

NSNotificationName const NSComboBoxWillPopUpNotification=@"NSComboBoxWillPopUpNotification",
    NSComboBoxWillDismissNotification=@"NSComboBoxWillDismissNotification",
    NSComboBoxSelectionIsChangingNotification=@"NSComboBoxSelectionIsChangingNotification",
    NSComboBoxSelectionDidChangeNotification=@"NSComboBoxSelectionDidChangeNotification";

@interface NSComboBox (MineCombo)
- (void)mineComboSelectionChanged;
- (void)mineComboReload;
- (void)mineComboScroll:(NSInteger)index toTop:(BOOL)top;
@end
@interface NSComboBoxCell () <NSTableViewDataSource> {
    NSMutableArray *_values;
    __weak id _comboDataSource;
    NSInteger _selectedIndex;
    NSTableView *_archiveTable;
}
@end
@implementation NSComboBoxCell
- (instancetype)init {
    if((self=[super init])) {
        _values=[NSMutableArray new];_selectedIndex=-1;
        _hasVerticalScroller=YES;_numberOfVisibleItems=5;_itemHeight=18;
        _intercellSpacing=NSMakeSize(2,2);
    }
    return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if((self=[super initWithCoder:coder])) {
        if([coder containsValueForKey:@"NSHasVerticalScroller"])
            self.hasVerticalScroller=[coder decodeBoolForKey:@"NSHasVerticalScroller"];
        if([coder containsValueForKey:@"NSVisibleItemCount"])
            self.numberOfVisibleItems=[coder decodeIntegerForKey:@"NSVisibleItemCount"];
        if([coder containsValueForKey:@"NSItemHeight"])
            self.itemHeight=[coder decodeDoubleForKey:@"NSItemHeight"];
        if([coder containsValueForKey:@"NSIntercellSpacing"])
            self.intercellSpacing=[coder decodeSizeForKey:@"NSIntercellSpacing"];
        if([coder containsValueForKey:@"NSUsesDataSource"])
            self.usesDataSource=[coder decodeBoolForKey:@"NSUsesDataSource"];
        if([coder containsValueForKey:@"NSCompletes"])
            self.completes=[coder decodeBoolForKey:@"NSCompletes"];
        else if([coder containsValueForKey:@"NSAutomaticTextCompletionStored"])
            self.completes=[coder decodeBoolForKey:@"NSAutomaticTextCompletionStored"];
        id values=[coder decodeObjectForKey:@"NSPopUpListData"];
        if(!values)values=[coder decodeObjectForKey:@"NSItems"];
        if(values) {
            if(![values isKindOfClass:NSArray.class])
                mineRaise(NSInvalidUnarchiveOperationException,@"Invalid combo-box item array");
            [_values addObjectsFromArray:values];
        }
        id table=[coder decodeObjectForKey:@"NSTableView"];
        if(table) {
            if(![table isKindOfClass:NSTableView.class])
                mineRaise(NSInvalidUnarchiveOperationException,@"Invalid combo-box table");
            _archiveTable=[table retain];
        }
        id source=[coder decodeObjectForKey:@"NSDataSource"];
        if(source)self.dataSource=source;
        if([coder containsValueForKey:@"NSSelectedIndex"])
            [self selectItemAtIndex:[coder decodeIntegerForKey:@"NSSelectedIndex"]];
    }
    return self;
}
- (id)dataSource { return _comboDataSource; }
- (void)setDataSource:(id)source { _comboDataSource=source;[self reloadData]; }
- (void)setUsesDataSource:(BOOL)value {
    if(_usesDataSource==value)return;
    _usesDataSource=value;_selectedIndex=-1;[self reloadData];
}
- (void)setNumberOfVisibleItems:(NSInteger)value { _numberOfVisibleItems=MAX(1,value); }
- (void)setItemHeight:(CGFloat)value { _itemHeight=value>0 ? value : 18; }
- (NSInteger)numberOfItems {
    if(!_usesDataSource)return _values.count;
    id source=_comboDataSource;
    if([self.controlView isKindOfClass:NSComboBox.class] && [source respondsToSelector:@selector(numberOfItemsInComboBox:)])
        return MAX(0,[source numberOfItemsInComboBox:(id)self.controlView]);
    if([source respondsToSelector:@selector(numberOfItemsInComboBoxCell:)])
        return MAX(0,[source numberOfItemsInComboBoxCell:self]);
    return 0;
}
- (id)itemObjectValueAtIndex:(NSInteger)index {
    if(index<0 || index>=self.numberOfItems)mineRaise(NSRangeException,@"Combo-box item out of range");
    if(!_usesDataSource)return _values[index];
    id source=_comboDataSource;
    if([self.controlView isKindOfClass:NSComboBox.class] && [source respondsToSelector:@selector(comboBox:objectValueForItemAtIndex:)])
        return [source comboBox:(id)self.controlView objectValueForItemAtIndex:index];
    if([source respondsToSelector:@selector(comboBoxCell:objectValueForItemAtIndex:)])
        return [source comboBoxCell:self objectValueForItemAtIndex:index];
    return nil;
}
- (NSArray *)objectValues {
    NSMutableArray *result=[NSMutableArray array];
    for(NSInteger i=0;i<self.numberOfItems;i++)[result addObject:[self itemObjectValueAtIndex:i] ?: NSNull.null];
    return [[result copy] autorelease];
}
- (NSInteger)indexOfItemWithObjectValue:(id)value {
    for(NSInteger i=0;i<self.numberOfItems;i++)if([[self itemObjectValueAtIndex:i] isEqual:value])return i;
    return -1;
}
- (NSInteger)indexOfSelectedItem { return _selectedIndex; }
- (id)objectValueOfSelectedItem {
    return _selectedIndex>=0 && _selectedIndex<self.numberOfItems ? [self itemObjectValueAtIndex:_selectedIndex] : nil;
}
- (void)selectItemAtIndex:(NSInteger)index {
    if(index< -1 || index>=self.numberOfItems)mineRaise(NSRangeException,@"Combo-box selection out of range");
    if(_selectedIndex==index)return;
    _selectedIndex=index;
    if(index>=0)[super setObjectValue:[self itemObjectValueAtIndex:index]];
    [self.controlView setNeedsDisplay:YES];
    if([self.controlView isKindOfClass:NSComboBox.class])[(NSComboBox *)self.controlView mineComboSelectionChanged];
}
- (void)setObjectValue:(id)value {
    [super setObjectValue:value];
    if(_selectedIndex>=0 && ![self.objectValueOfSelectedItem isEqual:value]) {
        _selectedIndex=-1;
        if([self.controlView isKindOfClass:NSComboBox.class])[(NSComboBox *)self.controlView mineComboSelectionChanged];
    }
}
- (void)selectItemWithObjectValue:(id)value {
    NSInteger index=[self indexOfItemWithObjectValue:value];if(index>=0)[self selectItemAtIndex:index];
}
- (void)deselectItemAtIndex:(NSInteger)index { if(index==_selectedIndex)[self selectItemAtIndex:-1]; }
- (void)mineRequireInternalItems {
    if(_usesDataSource)mineRaise(NSInternalInconsistencyException,@"A data-source combo box does not own its items");
}
- (void)insertItemWithObjectValue:(id)value atIndex:(NSInteger)index {
    [self mineRequireInternalItems];
    if(!value || index<0 || index>(NSInteger)_values.count)mineRaise(NSInvalidArgumentException,@"Invalid combo-box item");
    [_values insertObject:value atIndex:index];if(_selectedIndex>=index)_selectedIndex++;
    [self reloadData];
}
- (void)addItemWithObjectValue:(id)value { [self insertItemWithObjectValue:value atIndex:_values.count]; }
- (void)addItemsWithObjectValues:(NSArray *)values { for(id value in values)[self addItemWithObjectValue:value]; }
- (void)removeItemAtIndex:(NSInteger)index {
    [self mineRequireInternalItems];
    if(index<0 || index>=(NSInteger)_values.count)mineRaise(NSRangeException,@"Combo-box removal out of range");
    [_values removeObjectAtIndex:index];
    if(_selectedIndex==index)[self selectItemAtIndex:-1];else if(_selectedIndex>index)_selectedIndex--;
    [self reloadData];
}
- (void)removeItemWithObjectValue:(id)value {
    NSInteger index=[self indexOfItemWithObjectValue:value];if(index>=0)[self removeItemAtIndex:index];
}
- (void)removeAllItems {
    [self mineRequireInternalItems];[_values removeAllObjects];[self selectItemAtIndex:-1];[self reloadData];
}
- (void)reloadData {
    if(_selectedIndex>=self.numberOfItems)_selectedIndex=-1;
    [_archiveTable reloadData];
    [self.controlView setNeedsDisplay:YES];
    if([self.controlView isKindOfClass:NSComboBox.class])[(NSComboBox *)self.controlView mineComboReload];
}
- (void)noteNumberOfItemsChanged { [self reloadData]; }
- (void)scrollItemAtIndexToTop:(NSInteger)index {
    [_archiveTable scrollRowToVisible:index];
    if([self.controlView isKindOfClass:NSComboBox.class])[(NSComboBox *)self.controlView mineComboScroll:index toTop:YES];
}
- (void)scrollItemAtIndexToVisible:(NSInteger)index {
    [_archiveTable scrollRowToVisible:index];
    if([self.controlView isKindOfClass:NSComboBox.class])[(NSComboBox *)self.controlView mineComboScroll:index toTop:NO];
}
- (NSString *)completedString:(NSString *)string {
    id source=_comboDataSource;
    if(_usesDataSource && [self.controlView isKindOfClass:NSComboBox.class] && [source respondsToSelector:@selector(comboBox:completedString:)])
        return [source comboBox:(id)self.controlView completedString:string];
    if(_usesDataSource && [source respondsToSelector:@selector(comboBoxCell:completedString:)])
        return [source comboBoxCell:self completedString:string];
    for(id value in self.objectValues) {
        NSString *candidate=[value isKindOfClass:NSString.class] ? value : [value description];
        if([candidate hasPrefix:string])return candidate;
    }
    return nil;
}
- (NSInteger)numberOfRowsInTableView:(NSTableView *)table { return self.numberOfItems; }
- (id)tableView:(NSTableView *)table objectValueForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    return [self itemObjectValueAtIndex:row];
}
- (void)tableViewAction:(NSTableView *)table {
    if(table.selectedRow>=0)[self selectItemAtIndex:table.selectedRow];
}
- (NSRect)drawingRectForBounds:(NSRect)bounds {
    NSRect text=[super drawingRectForBounds:bounds];text.size.width=MAX(0,text.size.width-18);
    NSComboBox *view=[self.controlView isKindOfClass:NSComboBox.class] ? (id)self.controlView : nil;
    if(view) {
        CGFloat line=[@"M" sizeWithAttributes:@{NSFontAttributeName:self.font}].height;
        NSEdgeInsets insets=view.alignmentRectInsets;
        text.origin.y=NSMinY(bounds)+(view.flipped ? insets.top+view.firstBaselineOffsetFromTop-self.font.ascender
            : insets.bottom+view.lastBaselineOffsetFromBottom+self.font.descender);
        text.size.height=line;
    }
    return text;
}
- (NSSize)cellSize {
 NSSize size=[super cellSize];size.width+=18;
 // Combo boxes have their own theme metrics; the popup arrow is not a
 // rounded push button and does not determine the editor's fitting height.
 static const CGFloat heights[]={23,19,15,23},padding[]={40,31,28,40};
 NSUInteger theme=MIN((NSUInteger)self.controlSize,3);
 size.width+=padding[theme]-(self.bezeled || self.bordered ? 8 : 4)-18;
 size.height=heights[theme];return size;
}
- (id)copyWithZone:(NSZone *)zone {
    NSComboBoxCell *copy=[super copyWithZone:zone];
    [copy->_values setArray:_values];copy->_selectedIndex=_selectedIndex;
    copy.hasVerticalScroller=_hasVerticalScroller;copy.numberOfVisibleItems=_numberOfVisibleItems;
    copy.itemHeight=_itemHeight;copy.intercellSpacing=_intercellSpacing;copy.completes=_completes;
    copy->_usesDataSource=_usesDataSource;copy->_comboDataSource=_comboDataSource;
    return copy;
}
- (void)dealloc { [_values release];[_archiveTable release];[super dealloc]; }
@end

@interface MineComboArrow : NSPopUpButton
@end
@interface NSPopUpButton (MineComboTracking)
- (CGFloat)minePopupRowHeight;
- (NSInteger)minePopupVisibleRows;
- (BOOL)minePopupScrollItem:(NSInteger)index toTop:(BOOL)top;
@end
@implementation MineComboArrow
- (BOOL)ignoresMultiClick {
    // This arrow is the implementation of the combo box's cell, not a
    // separately configurable public control inside the combo box.
    return [super ignoresMultiClick] || [(NSComboBox *)self.superview ignoresMultiClick];
}
- (NSSize)intrinsicContentSize { return NSMakeSize(NSViewNoIntrinsicMetric,NSViewNoIntrinsicMetric); }
- (CGFloat)minePopupRowHeight {
    NSComboBox *combo=(id)self.superview;return MAX(1,combo.itemHeight+combo.intercellSpacing.height);
}
- (NSInteger)minePopupVisibleRows { return [(NSComboBox *)self.superview numberOfVisibleItems]; }
- (void)drawRect:(NSRect)dirty {
    [self.enabled ? NSColor.controlTextColor : NSColor.disabledControlTextColor setFill];
    NSBezierPath *path=[NSBezierPath bezierPath];CGFloat x=NSMidX(self.bounds),y=NSMidY(self.bounds);
    [path moveToPoint:NSMakePoint(x-3,y+(self.flipped ? -1 : 1))];
    [path lineToPoint:NSMakePoint(x+3,y+(self.flipped ? -1 : 1))];
    [path lineToPoint:NSMakePoint(x,y+(self.flipped ? 2 : -2))];[path closePath];[path fill];
}
@end
@interface NSComboBox () <NSMenuDelegate> {
    MineComboArrow *_arrow;
    BOOL _reloadingMenu;
    BOOL _skipCompletion;
}
@end
@implementation NSComboBox
- (NSEdgeInsets)alignmentRectInsets {
 static const NSEdgeInsets values[]={{1,1,2,3},{1,1,2,2},{1,1,1,3},{1,1,2,3}};
 return values[MIN((NSUInteger)self.controlSize,3)];
}
- (CGFloat)firstBaselineOffsetFromTop {
 static const CGFloat values[]={15,13,12,15};
 return values[MIN((NSUInteger)self.controlSize,3)]+round(-self.font.descender)-round(-[NSFont systemFontOfSize:13].descender);
}
- (CGFloat)lastBaselineOffsetFromBottom { return self.intrinsicContentSize.height-self.firstBaselineOffsetFromTop; }
+ (void)initialize { if(self==NSComboBox.class)[self setCellClass:NSComboBoxCell.class]; }
- (instancetype)initWithFrame:(NSRect)frame {
    if((self=[super initWithFrame:frame])) {
        _arrow=[[MineComboArrow alloc] initWithFrame:NSMakeRect(MAX(0,frame.size.width-18),0,18,frame.size.height)];
        _arrow.autoresizingMask=NSViewMinXMargin|NSViewHeightSizable;
        _arrow.bordered=NO;_arrow.menu.delegate=self;_arrow.autoenablesItems=NO;
        [self addSubview:_arrow];
    }
    return self;
}
- (NSComboBoxCell *)mineComboCell { return (NSComboBoxCell *)self.cell; }
- (void)setCell:(NSCell *)cell {
    [super setCell:cell];[self mineComboReload];
}
- (void)setEnabled:(BOOL)enabled { [super setEnabled:enabled];_arrow.enabled=enabled; }
#define COMBO_GET(T,name) - (T)name { return self.mineComboCell.name; }
COMBO_GET(BOOL,hasVerticalScroller) COMBO_GET(BOOL,usesDataSource) COMBO_GET(BOOL,completes)
COMBO_GET(NSSize,intercellSpacing) COMBO_GET(CGFloat,itemHeight) COMBO_GET(NSInteger,numberOfVisibleItems)
COMBO_GET(id,dataSource) COMBO_GET(NSInteger,numberOfItems) COMBO_GET(NSInteger,indexOfSelectedItem)
COMBO_GET(NSArray *,objectValues) COMBO_GET(id,objectValueOfSelectedItem)
#undef COMBO_GET
#define COMBO_SET(T,Name,property) - (void)set##Name:(T)value { self.mineComboCell.property=value; }
COMBO_SET(BOOL,HasVerticalScroller,hasVerticalScroller) COMBO_SET(BOOL,UsesDataSource,usesDataSource)
COMBO_SET(BOOL,Completes,completes) COMBO_SET(NSSize,IntercellSpacing,intercellSpacing)
COMBO_SET(CGFloat,ItemHeight,itemHeight) COMBO_SET(NSInteger,NumberOfVisibleItems,numberOfVisibleItems)
COMBO_SET(id,DataSource,dataSource)
#undef COMBO_SET
#define COMBO_PASS(T,method) - (void)method:(T)value { [self.mineComboCell method:value]; }
COMBO_PASS(id,addItemWithObjectValue) COMBO_PASS(NSArray *,addItemsWithObjectValues)
COMBO_PASS(id,removeItemWithObjectValue) COMBO_PASS(NSInteger,removeItemAtIndex)
COMBO_PASS(NSInteger,selectItemAtIndex) COMBO_PASS(id,selectItemWithObjectValue)
COMBO_PASS(NSInteger,deselectItemAtIndex) COMBO_PASS(NSInteger,scrollItemAtIndexToTop)
COMBO_PASS(NSInteger,scrollItemAtIndexToVisible)
#undef COMBO_PASS
- (void)insertItemWithObjectValue:(id)value atIndex:(NSInteger)index { [self.mineComboCell insertItemWithObjectValue:value atIndex:index]; }
- (void)removeAllItems { [self.mineComboCell removeAllItems]; }
- (id)itemObjectValueAtIndex:(NSInteger)index { return [self.mineComboCell itemObjectValueAtIndex:index]; }
- (NSInteger)indexOfItemWithObjectValue:(id)value { return [self.mineComboCell indexOfItemWithObjectValue:value]; }
- (NSString *)completedString:(NSString *)string { return [self.mineComboCell completedString:string]; }
- (void)reloadData { [self.mineComboCell reloadData]; }
- (void)noteNumberOfItemsChanged { [self.mineComboCell noteNumberOfItemsChanged]; }
- (void)mineComboScroll:(NSInteger)index toTop:(BOOL)top { [_arrow minePopupScrollItem:index toTop:top]; }
- (void)mineComboNotify:(NSString *)name selector:(SEL)selector {
    NSNotification *note=[NSNotification notificationWithName:name object:self];
    [NSNotificationCenter.defaultCenter postNotification:note];
    id delegate=self.delegate;if([delegate respondsToSelector:selector])[delegate performSelector:selector withObject:note];
}
- (void)mineComboSelectionChanged {
    NSText *editor=self.currentEditor;
    if(editor){editor.string=self.stringValue;[editor selectAll:self];}
    [self mineComboNotify:NSComboBoxSelectionDidChangeNotification selector:@selector(comboBoxSelectionDidChange:)];
}
- (void)mineComboReload {
    if(!_arrow || _reloadingMenu)return;
    _reloadingMenu=YES;
    @try {
        NSMenu *menu=_arrow.menu;[menu removeAllItems];menu.minimumWidth=self.frame.size.width;
        for(NSInteger i=0;i<self.numberOfItems;i++) {
            id value=[self itemObjectValueAtIndex:i];
            NSMenuItem *item=[menu addItemWithTitle:[value isKindOfClass:NSString.class] ? value : ([value description] ?: @"")
                action:@selector(mineComboChoose:) keyEquivalent:@""];
            item.tag=i;item.target=self;item.state=i==self.indexOfSelectedItem;
        }
        [_arrow selectItemAtIndex:self.indexOfSelectedItem];
    } @finally { _reloadingMenu=NO; }
}
- (void)mineComboChoose:(NSMenuItem *)item {
    [self mineComboNotify:NSComboBoxSelectionIsChangingNotification selector:@selector(comboBoxSelectionIsChanging:)];
    [self selectItemAtIndex:item.tag];
    [self sendAction:self.action to:self.target];
}
- (void)menuNeedsUpdate:(NSMenu *)menu { [self.window makeFirstResponder:nil];[self mineComboReload]; }
- (void)menuWillOpen:(NSMenu *)menu {
    [self mineComboNotify:NSComboBoxWillPopUpNotification selector:@selector(comboBoxWillPopUp:)];
}
- (void)menuDidClose:(NSMenu *)menu {
    [self mineComboNotify:NSComboBoxWillDismissNotification selector:@selector(comboBoxWillDismiss:)];
}
- (void)performClick:(id)sender {
    if(self.enabled){[self mineComboReload];[_arrow performClick:sender];}
}
- (BOOL)mineHandleEditingEvent:(NSEvent *)event {
    _skipCompletion=event.keyCode==51 || event.keyCode==117;
    if(event.keyCode!=125 && event.keyCode!=126)return NO;
    if(event.modifierFlags&NSEventModifierFlagOption){[self performClick:self];return YES;}
    NSInteger count=self.numberOfItems;if(!count)return YES;
    NSInteger index=self.indexOfSelectedItem;
    index=index<0 ? (event.keyCode==125 ? 0 : count-1) : MAX(0,MIN(count-1,index+(event.keyCode==125 ? 1 : -1)));
    [self mineComboNotify:NSComboBoxSelectionIsChangingNotification selector:@selector(comboBoxSelectionIsChanging:)];
    [self selectItemAtIndex:index];[self sendAction:self.action to:self.target];return YES;
}
- (void)keyDown:(NSEvent *)event {
    if([self mineHandleEditingEvent:event])return;
    if(!self.editable && ([event.characters isEqual:@" "] || event.keyCode==36)){[self performClick:self];return;}
    [super keyDown:event];
}
- (void)mouseDown:(NSEvent *)event {
    if([self mineHandleIgnoredMultiClick:event])return;
    if(!self.enabled)return;
    if(!self.editable){[self performClick:self];return;}
    [super mouseDown:event];
}
- (void)mineModified:(NSTextView *)editor {
    if(!_skipCompletion && self.completes && editor.selectedRange.length==0 && NSMaxRange(editor.selectedRange)==editor.string.length) {
        NSString *prefix=editor.string,*complete=prefix.length ? [self completedString:prefix] : nil;
        if(complete.length>prefix.length && [complete hasPrefix:prefix]) {
            editor.string=complete;editor.selectedRange=NSMakeRange(prefix.length,complete.length-prefix.length);
        }
    }
    _skipCompletion=NO;
    [super mineModified:editor];
}
- (void)dealloc { _arrow.menu.delegate=nil;[_arrow release];[super dealloc]; }
@end
