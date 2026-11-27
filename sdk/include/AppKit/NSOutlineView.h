/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSTableView.h>
@class NSOutlineView;
enum { NSOutlineViewDropOnItemIndex=-1 };
@protocol NSOutlineViewDataSource <NSTableViewDataSource>
- (NSInteger)outlineView:(NSOutlineView *)view numberOfChildrenOfItem:(id)item;
- (id)outlineView:(NSOutlineView *)view child:(NSInteger)index ofItem:(id)item;
- (BOOL)outlineView:(NSOutlineView *)view isItemExpandable:(id)item;
@optional
- (NSDragOperation)outlineView:(NSOutlineView *)view validateDrop:(id<NSDraggingInfo>)info
                  proposedItem:(id)item proposedChildIndex:(NSInteger)index;
- (BOOL)outlineView:(NSOutlineView *)view acceptDrop:(id<NSDraggingInfo>)info item:(id)item childIndex:(NSInteger)index;
- (id)outlineView:(NSOutlineView *)view
    objectValueForTableColumn:(NSTableColumn *)column
                       byItem:(id)item;
- (id)outlineView:(NSOutlineView *)view persistentObjectForItem:(id)item;
- (id)outlineView:(NSOutlineView *)view itemForPersistentObject:(id)object;
@end
@protocol NSOutlineViewDelegate <NSTableViewDelegate>
@optional
- (NSView *)outlineView:(NSOutlineView *)view
     viewForTableColumn:(NSTableColumn *)column
                   item:(id)item;
- (BOOL)outlineView:(NSOutlineView *)view shouldSelectItem:(id)item;
- (BOOL)outlineView:(NSOutlineView *)view shouldTypeSelectForEvent:(NSEvent *)event withCurrentSearchString:(NSString *)search;
- (NSString *)outlineView:(NSOutlineView *)view typeSelectStringForTableColumn:(NSTableColumn *)column item:(id)item;
- (id)outlineView:(NSOutlineView *)view nextTypeSelectMatchFromItem:(id)start toItem:(id)end forString:(NSString *)search;
- (BOOL)outlineView:(NSOutlineView *)view isGroupItem:(id)item;
- (BOOL)outlineView:(NSOutlineView *)view shouldShowOutlineCellForItem:(id)item;
- (CGFloat)outlineView:(NSOutlineView *)view heightOfRowByItem:(id)item;
- (NSTableRowView *)outlineView:(NSOutlineView *)view rowViewForItem:(id)item;
- (BOOL)outlineView:(NSOutlineView *)view shouldExpandItem:(id)item;
- (BOOL)outlineView:(NSOutlineView *)view shouldCollapseItem:(id)item;
- (void)outlineViewSelectionDidChange:(NSNotification *)note;
- (void)outlineViewItemWillExpand:(NSNotification *)note;
- (void)outlineViewItemDidExpand:(NSNotification *)note;
- (void)outlineViewItemWillCollapse:(NSNotification *)note;
- (void)outlineViewItemDidCollapse:(NSNotification *)note;
- (void)outlineView:(NSOutlineView *)view didClickTableColumn:(NSTableColumn *)column;
- (NSCell *)outlineView:(NSOutlineView *)view
    dataCellForTableColumn:(NSTableColumn *)column
                      item:(id)item;
- (void)outlineView:(NSOutlineView *)view
    willDisplayCell:(NSCell *)cell
     forTableColumn:(NSTableColumn *)column
               item:(id)item;
@end
FOUNDATION_EXPORT NSNotificationName const NSOutlineViewSelectionDidChangeNotification;
FOUNDATION_EXPORT NSNotificationName const NSOutlineViewItemWillExpandNotification, NSOutlineViewItemDidExpandNotification,
    NSOutlineViewItemWillCollapseNotification, NSOutlineViewItemDidCollapseNotification;
@interface NSOutlineView : NSTableView
@property(nonatomic, assign) id<NSOutlineViewDataSource> dataSource;
@property(nonatomic, assign) id<NSOutlineViewDelegate> delegate;
@property(nonatomic, retain) NSTableColumn *outlineTableColumn;
@property(nonatomic) CGFloat indentationPerLevel;
@property(nonatomic) BOOL autoresizesOutlineColumn;
@property(nonatomic) BOOL autosaveExpandedItems;
- (id)itemAtRow:(NSInteger)row;
- (NSInteger)rowForItem:(id)item;
- (NSInteger)levelForRow:(NSInteger)row;
- (NSInteger)levelForItem:(id)item;
- (id)parentForItem:(id)item;
- (BOOL)isExpandable:(id)item;
- (BOOL)isItemExpanded:(id)item;
- (void)expandItem:(id)item;
- (void)expandItem:(id)item expandChildren:(BOOL)recursive;
- (void)collapseItem:(id)item;
- (void)collapseItem:(id)item collapseChildren:(BOOL)recursive;
- (void)reloadItem:(id)item;
- (void)reloadItem:(id)item reloadChildren:(BOOL)children;
- (NSRect)frameOfOutlineCellAtRow:(NSInteger)row;
- (void)setDropItem:(id)item dropChildIndex:(NSInteger)index;
@end
