/* SPDX-License-Identifier: MIT */
#import "../Foundation/FoundationPrivate.h"
#import "AppKitPrivate.h"
#include <algorithm>
#include <unordered_map>
#include <vector>
@interface NSTableView (MineOutlineRows)
- (CGFloat)mineHeightOfRow:(NSInteger)row;
- (void)mineHeaderClickedColumn:(NSTableColumn *)column;
- (BOOL)mineIsGroupRow:(NSInteger)row;
- (NSTableRowView *)mineRowViewForRow:(NSInteger)row;
- (NSDragOperation)mineValidateDrop:(id<NSDraggingInfo>)info row:(NSInteger)row operation:(NSTableViewDropOperation)operation;
- (BOOL)mineAcceptDrop:(id<NSDraggingInfo>)info;
- (BOOL)mineShouldTypeSelectForEvent:(NSEvent *)event search:(NSString *)search;
- (NSString *)mineTypeSelectStringForColumn:(NSTableColumn *)column row:(NSInteger)row;
- (NSInteger)mineTypeSelectMatchFromRow:(NSInteger)start toRow:(NSInteger)end search:(NSString *)search;
- (NSInteger)mineDefaultTypeSelectMatchFromRow:(NSInteger)start toRow:(NSInteger)end search:(NSString *)search;
@end
NSNotificationName const NSOutlineViewSelectionDidChangeNotification =
    @"NSOutlineViewSelectionDidChangeNotification";
NSNotificationName const NSOutlineViewItemWillExpandNotification = @"NSOutlineViewItemWillExpandNotification";
NSNotificationName const NSOutlineViewItemDidExpandNotification = @"NSOutlineViewItemDidExpandNotification";
NSNotificationName const NSOutlineViewItemWillCollapseNotification = @"NSOutlineViewItemWillCollapseNotification";
NSNotificationName const NSOutlineViewItemDidCollapseNotification = @"NSOutlineViewItemDidCollapseNotification";
@implementation NSOutlineView {
    NSMutableArray *_items;
    NSMutableDictionary *_expanded;
    id _dropItem;
    NSInteger _dropChildIndex;
    BOOL _autosaveExpandedItems,_loadingExpansion,_needsExpansionRestore;
    std::vector<NSInteger> _parents, _levels;
    std::unordered_map<id, NSInteger> _rowsByItem;
}
@dynamic delegate, dataSource;
// PXSourceList exposes its public controller through overridden accessors and
// installs a distinct outline data source in the superclass.
- (id<NSOutlineViewDataSource>)mineOutlineSource {
    return (id)[super dataSource];
}
- (id<NSOutlineViewDelegate>)mineOutlineDelegate {
    return (id)[super delegate];
}
- (BOOL)mineShouldTypeSelectForEvent:(NSEvent *)event search:(NSString *)search {
    id<NSOutlineViewDelegate> delegate=[self mineOutlineDelegate];
    return [delegate respondsToSelector:@selector(outlineView:shouldTypeSelectForEvent:withCurrentSearchString:)]
        ? [delegate outlineView:self shouldTypeSelectForEvent:event withCurrentSearchString:search]
        : YES;
}
- (NSString *)mineTypeSelectStringForColumn:(NSTableColumn *)column row:(NSInteger)row {
    id<NSOutlineViewDelegate> delegate=[self mineOutlineDelegate];
    return [delegate respondsToSelector:@selector(outlineView:typeSelectStringForTableColumn:item:)]
        ? [delegate outlineView:self typeSelectStringForTableColumn:column item:[self itemAtRow:row]]
        : [[self preparedCellAtColumn:[self.tableColumns indexOfObjectIdenticalTo:column] row:row] stringValue];
}
- (NSInteger)mineTypeSelectMatchFromRow:(NSInteger)start toRow:(NSInteger)end search:(NSString *)search {
    id<NSOutlineViewDelegate> delegate=[self mineOutlineDelegate];
    if ([delegate respondsToSelector:@selector(outlineView:nextTypeSelectMatchFromItem:toItem:forString:)]) {
        id item=[delegate outlineView:self nextTypeSelectMatchFromItem:[self itemAtRow:start] toItem:[self itemAtRow:end] forString:search];
        NSInteger row=[self rowForItem:item];
        return row>=start && row<=end ? row : -1;
    }
    return [super mineDefaultTypeSelectMatchFromRow:start toRow:end search:search];
}
- (NSCell *)preparedCellAtColumn:(NSInteger)index row:(NSInteger)row {
    if (index<0 || index>=self.numberOfColumns || row<0 || row>=self.numberOfRows) return nil;
    NSTableColumn *column=self.tableColumns[index];id item=[self itemAtRow:row];
    id<NSOutlineViewDelegate> delegate=[self mineOutlineDelegate];
    NSCell *prototype=[delegate respondsToSelector:@selector(outlineView:dataCellForTableColumn:item:)]
        ? [delegate outlineView:self dataCellForTableColumn:column item:item] : column.dataCell;
    NSCell *cell=[[prototype copy] autorelease];cell.controlView=self;
    id<NSOutlineViewDataSource> source=[self mineOutlineSource];
    if ([source respondsToSelector:@selector(outlineView:objectValueForTableColumn:byItem:)])
        cell.objectValue=[source outlineView:self objectValueForTableColumn:column byItem:item];
    if ([delegate respondsToSelector:@selector(outlineView:willDisplayCell:forTableColumn:item:)])
        [delegate outlineView:self willDisplayCell:cell forTableColumn:column item:item];
    return cell;
}
- (void)mineHeaderClickedColumn:(NSTableColumn *)column {
    id<NSOutlineViewDelegate> delegate=[self mineOutlineDelegate];
    if([delegate respondsToSelector:@selector(outlineView:didClickTableColumn:)])
        [delegate outlineView:self didClickTableColumn:column];
    else [super mineHeaderClickedColumn:column];
}
- (NSString *)mineExpansionKey { return [@"NSOutlineView Expanded Items " stringByAppendingString:self.autosaveName]; }
- (void)setAutosaveName:(NSString *)name {
    if(name==super.autosaveName || [name isEqual:super.autosaveName])return;
    [super setAutosaveName:name];_needsExpansionRestore=YES;[self mineRestoreExpandedItems];
}
- (BOOL)autosaveExpandedItems { return _autosaveExpandedItems; }
- (void)setAutosaveExpandedItems:(BOOL)value {
    _autosaveExpandedItems=value;
    if(value){_needsExpansionRestore=YES;[self mineRestoreExpandedItems];}
}
- (void)mineSaveExpandedItems {
    if(!_autosaveExpandedItems || _loadingExpansion || !self.autosaveName.length)return;
    id<NSOutlineViewDataSource> source=[self mineOutlineSource];
    NSMutableArray *identifiers=[NSMutableArray array];
    for(id item in _expanded.allValues) {
        id identifier=[source respondsToSelector:@selector(outlineView:persistentObjectForItem:)]
            ? [source outlineView:self persistentObjectForItem:item] : ([item isKindOfClass:NSString.class] ? item : nil);
        if(identifier && ![identifiers containsObject:identifier])[identifiers addObject:identifier];
    }
    // Identifiers use the existing defaults property-list codec. Custom NSCoding
    // objects need a keyed-archive writer before they can be persisted here.
    [NSUserDefaults.standardUserDefaults setObject:identifiers forKey:[self mineExpansionKey]];
    [NSUserDefaults.standardUserDefaults synchronize];
}
- (void)mineRestoreExpandedItems {
    if(!_autosaveExpandedItems || _loadingExpansion || !_needsExpansionRestore || !self.autosaveName.length || ![self mineOutlineSource])return;
    _needsExpansionRestore=NO;_loadingExpansion=YES;
    @try {
        id<NSOutlineViewDataSource> source=[self mineOutlineSource];
        for(id identifier in [NSUserDefaults.standardUserDefaults arrayForKey:[self mineExpansionKey]]) {
            id item=[source respondsToSelector:@selector(outlineView:itemForPersistentObject:)]
                ? [source outlineView:self itemForPersistentObject:identifier] : ([identifier isKindOfClass:NSString.class] ? identifier : nil);
            if(item)[self expandItem:item];
        }
    } @finally { _loadingExpansion=NO; }
}
- (instancetype)initWithFrame:(NSRect)r {
    if ((self = [super initWithFrame:r])) {
        _items = [NSMutableArray new];
        _expanded = [NSMutableDictionary new];
        _indentationPerLevel = 16;
        _autoresizesOutlineColumn = YES;
        _dropChildIndex=NSOutlineViewDropOnItemIndex;
    }
    return self;
}
- (NSInteger)mineRowCount {
    return _items.count;
}
- (CGFloat)mineHeightOfRow:(NSInteger)row {
    id<NSOutlineViewDelegate> delegate=[self mineOutlineDelegate];
    return [delegate respondsToSelector:@selector(outlineView:heightOfRowByItem:)]
        ? [delegate outlineView:self heightOfRowByItem:[self itemAtRow:row]] : [super mineHeightOfRow:row];
}
- (BOOL)mineIsGroupRow:(NSInteger)row {
    id<NSOutlineViewDelegate> delegate=[self mineOutlineDelegate];
    return [delegate respondsToSelector:@selector(outlineView:isGroupItem:)] &&
        [delegate outlineView:self isGroupItem:[self itemAtRow:row]];
}
- (NSTableRowView *)mineRowViewForRow:(NSInteger)row {
    id<NSOutlineViewDelegate> delegate=[self mineOutlineDelegate];
    return [delegate respondsToSelector:@selector(outlineView:rowViewForItem:)]
        ? [delegate outlineView:self rowViewForItem:[self itemAtRow:row]] : [super mineRowViewForRow:row];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if((self=[super initWithCoder:coder])) {
        if([coder containsValueForKey:@"NSOutlineViewAutoresizesOutlineColumnKey"])
            self.autoresizesOutlineColumn=[coder decodeBoolForKey:@"NSOutlineViewAutoresizesOutlineColumnKey"];
        if([coder containsValueForKey:@"NSOutlineViewIndentationPerLevelKey"])
            self.indentationPerLevel=[coder decodeDoubleForKey:@"NSOutlineViewIndentationPerLevelKey"];
    }
    return self;
}
- (id)itemAtRow:(NSInteger)i {
    return i >= 0 && (NSUInteger)i < _items.count ? _items[i] : nil;
}
- (NSInteger)rowForItem:(id)item {
    auto it = _rowsByItem.find(item);
    return it == _rowsByItem.end() ? -1 : it->second;
}
- (NSInteger)levelForRow:(NSInteger)i {
    return i >= 0 && (size_t)i < _levels.size() ? _levels[i] : -1;
}
- (NSInteger)levelForItem:(id)item {
    return [self levelForRow:[self rowForItem:item]];
}
- (id)parentForItem:(id)item {
    NSInteger i = [self rowForItem:item];
    return i < 0 ? nil : [self itemAtRow:_parents[i]];
}
- (BOOL)isExpandable:(id)item {
    return !item || [[self mineOutlineSource] outlineView:self isItemExpandable:item];
}
- (BOOL)isItemExpanded:(id)item {
    return !item || _expanded[[NSValue valueWithPointer:item]] != nil;
}
- (void)mineAppendChildren:(id)item parentRow:(NSInteger)parent level:(NSInteger)level {
    NSInteger count = [[self mineOutlineSource] outlineView:self numberOfChildrenOfItem:item];
    for (NSInteger i = 0; i < count; ++i) {
        id child = [[self mineOutlineSource] outlineView:self child:i ofItem:item];
        if (!child || _rowsByItem.count(child))
            mineRaise(NSInvalidArgumentException, @"Outline items must be non-nil and unique");
        NSInteger row = _items.count;
        [_items addObject:child];
        _parents.push_back(parent);
        _levels.push_back(level);
        _rowsByItem.emplace(child, row);
        if ([self isItemExpanded:child] && [self isExpandable:child])
            [self mineAppendChildren:child parentRow:row level:level + 1];
    }
}
- (void)reloadData {
    NSMutableArray *selected = [NSMutableArray array];
    [self.selectedRowIndexes enumerateIndexesUsingBlock:^(NSUInteger i, BOOL *stop) {
      id item = [self itemAtRow:i];
      if (item)
          [selected addObject:item];
    }];
    [_items removeAllObjects];
    _rowsByItem.clear();
    _parents.clear();
    _levels.clear();
    [self mineAppendChildren:nil parentRow:-1 level:0];
    NSMutableIndexSet *restored = [NSMutableIndexSet indexSet];
    for (id item in selected) {
        NSInteger i = [self rowForItem:item];
        if (i >= 0)
            [restored addIndex:i];
    }
    [self mineSelect:restored];
    [super reloadData];
    [self mineRestoreExpandedItems];
}
- (void)setDataSource:(id<NSOutlineViewDataSource>)source {
    if (source != [super dataSource]) {
        [_expanded removeAllObjects];
        _needsExpansionRestore=YES;
    }
    [super setDataSource:source];
}
- (void)reloadItem:(id)item {
    [self reloadItem:item reloadChildren:NO];
}
- (void)setDropItem:(id)item dropChildIndex:(NSInteger)index {
    if(index<NSOutlineViewDropOnItemIndex)mineRaise(NSInvalidArgumentException,@"Invalid outline drop child index");
    [item retain];[_dropItem release];_dropItem=item;_dropChildIndex=index;
    if (index==NSOutlineViewDropOnItemIndex) [self setDropRow:[self rowForItem:item] dropOperation:NSTableViewDropOn];
    else {
        NSInteger count=[self.dataSource outlineView:self numberOfChildrenOfItem:item];
        id next=index<count ? [self.dataSource outlineView:self child:index ofItem:item] : nil;
        [self setDropRow:next ? [self rowForItem:next] : self.numberOfRows dropOperation:NSTableViewDropAbove];
    }
}
- (NSDragOperation)mineValidateDrop:(id<NSDraggingInfo>)info row:(NSInteger)row operation:(NSTableViewDropOperation)operation {
    id<NSOutlineViewDataSource> source=self.dataSource;
    if (![source respondsToSelector:@selector(outlineView:validateDrop:proposedItem:proposedChildIndex:)])
        return [super mineValidateDrop:info row:row operation:operation];
    id item=row<self.numberOfRows ? [self itemAtRow:row] : nil;
    NSInteger index=NSOutlineViewDropOnItemIndex;
    if (operation==NSTableViewDropAbove) {
        id parent=item ? [self parentForItem:item] : nil;
        NSInteger count=[source outlineView:self numberOfChildrenOfItem:parent];
        index=count;
        for (NSInteger i=0;item && i<count;++i)
            if ([source outlineView:self child:i ofItem:parent]==item) { index=i; break; }
        item=parent;
    }
    [self setDropItem:item dropChildIndex:index];
    return [source outlineView:self validateDrop:info proposedItem:item proposedChildIndex:index];
}
- (BOOL)mineAcceptDrop:(id<NSDraggingInfo>)info {
    return [self.dataSource respondsToSelector:@selector(outlineView:acceptDrop:item:childIndex:)]
        ? [self.dataSource outlineView:self acceptDrop:info item:_dropItem childIndex:_dropChildIndex]
        : [super mineAcceptDrop:info];
}
- (void)reloadItem:(id)item reloadChildren:(BOOL)recursive {
    [self reloadData];
}
- (void)mineNotifyExpansion:(NSNotificationName)name selector:(SEL)selector item:(id)item {
    NSNotification *notification = [NSNotification notificationWithName:name object:self userInfo:@{@"NSObject":item}];
    [NSNotificationCenter.defaultCenter postNotification:notification];
    id delegate = [self mineOutlineDelegate];
    if ([delegate respondsToSelector:selector]) {
        void (*callback)(id,SEL,NSNotification *) = (void (*)(id,SEL,NSNotification *))[delegate methodForSelector:selector];
        callback(delegate,selector,notification);
    }
}
- (BOOL)mineSetItem:(id)item
           expanded:(BOOL)expanded
          recursive:(BOOL)recursive
            visited:(NSMutableSet *)visited changedItems:(NSMutableArray *)changedItems {
    BOOL changed=NO;
    if (item) {
        NSValue *key = [NSValue valueWithPointer:item];
        if ([visited containsObject:key])
            return NO;
        [visited addObject:key];
        if (![self isExpandable:item])
            return NO;
        if (expanded && ![self isItemExpanded:item]) {
            if ([[self mineOutlineDelegate]
                    respondsToSelector:@selector(outlineView:shouldExpandItem:)] &&
                ![[self mineOutlineDelegate] outlineView:self shouldExpandItem:item])
                return NO;
            [self mineNotifyExpansion:NSOutlineViewItemWillExpandNotification selector:@selector(outlineViewItemWillExpand:) item:item];
            _expanded[key] = item;
            [changedItems addObject:item];
            changed=YES;
        } else if (!expanded && [self isItemExpanded:item]) {
            if ([[self mineOutlineDelegate]
                    respondsToSelector:@selector(outlineView:shouldCollapseItem:)] &&
                ![[self mineOutlineDelegate] outlineView:self shouldCollapseItem:item])
                return NO;
            [self mineNotifyExpansion:NSOutlineViewItemWillCollapseNotification selector:@selector(outlineViewItemWillCollapse:) item:item];
            [changedItems addObject:item];
            [_expanded removeObjectForKey:key];
            changed=YES;
        }
    }
    if (recursive || !item) {
        NSInteger count = [[self mineOutlineSource] outlineView:self numberOfChildrenOfItem:item];
        for (NSInteger i = 0; i < count; ++i) {
            id child = [[self mineOutlineSource] outlineView:self child:i ofItem:item];
            if (!child)
                mineRaise(NSInvalidArgumentException, @"Missing outline item");
            changed=[self mineSetItem:child expanded:expanded recursive:recursive visited:visited changedItems:changedItems] || changed;
        }
    }
    return changed;
}
- (void)expandItem:(id)item {
    [self expandItem:item expandChildren:NO];
}
- (void)expandItem:(id)item expandChildren:(BOOL)recursive {
    NSInteger before = [self mineExposedDepth];
    NSMutableArray *changed = [NSMutableArray array];
    if(![self mineSetItem:item expanded:YES recursive:recursive visited:[NSMutableSet set] changedItems:changed])return;
    [self reloadData];
    [self mineResizeOutlineFromDepth:before];
    [self mineSaveExpandedItems];
    for (id entry in changed)
        [self mineNotifyExpansion:NSOutlineViewItemDidExpandNotification selector:@selector(outlineViewItemDidExpand:) item:entry];
}
- (void)collapseItem:(id)item {
    [self collapseItem:item collapseChildren:NO];
}
- (void)collapseItem:(id)item collapseChildren:(BOOL)recursive {
    NSInteger before = [self mineExposedDepth];
    NSMutableArray *changed = [NSMutableArray array];
    if(![self mineSetItem:item expanded:NO recursive:recursive visited:[NSMutableSet set] changedItems:changed])return;
    [self reloadData];
    [self mineResizeOutlineFromDepth:before];
    [self mineSaveExpandedItems];
    for (id entry in changed)
        [self mineNotifyExpansion:NSOutlineViewItemDidCollapseNotification selector:@selector(outlineViewItemDidCollapse:) item:entry];
}
- (NSInteger)mineExposedDepth {
    NSInteger depth = 0;
    for (NSInteger level : _levels)
        depth = std::max(depth, level);
    return depth;
}
- (void)mineResizeOutlineFromDepth:(NSInteger)before {
    if (_autoresizesOutlineColumn) {
        NSTableColumn *column = self.outlineTableColumn;
        column.width += ([self mineExposedDepth] - before) * _indentationPerLevel;
    }
}
- (NSTableColumn *)outlineTableColumn {
    return _outlineTableColumn ?: self.tableColumns.firstObject;
}
- (NSRect)frameOfOutlineCellAtRow:(NSInteger)i {
    if (![self isExpandable:[self itemAtRow:i]] || ![self itemAtRow:i])
        return NSZeroRect;
    id<NSOutlineViewDelegate> delegate=[self mineOutlineDelegate];
    if([delegate respondsToSelector:@selector(outlineView:shouldShowOutlineCellForItem:)]) {
        if(![delegate outlineView:self shouldShowOutlineCellForItem:[self itemAtRow:i]])return NSZeroRect;
    } else if(self.selectionHighlightStyle==NSTableViewSelectionHighlightStyleSourceList && [self mineIsGroupRow:i])
        return NSZeroRect;
    NSInteger col = [self.tableColumns indexOfObjectIdenticalTo:self.outlineTableColumn];
    if (col == NSNotFound)
        return NSZeroRect;
    NSRect r = [super frameOfCellAtColumn:col row:i];
    r.origin.x += _indentationPerLevel * [self levelForRow:i];
    r.size.width = _indentationPerLevel;
    return r;
}
- (NSRect)frameOfCellAtColumn:(NSInteger)c row:(NSInteger)i {
    NSRect r = [super frameOfCellAtColumn:c row:i];
    if (c >= 0 && c < self.numberOfColumns && self.tableColumns[c] == self.outlineTableColumn) {
        CGFloat inset = (_indentationPerLevel * ([self levelForRow:i] + 1));
        r.origin.x += inset;
        r.size.width = std::max(0., r.size.width - inset);
    }
    return r;
}
- (void)minePaintRow:(NSInteger)i view:(NSTableRowView *)v dirty:(NSRect)dirty {
    [super minePaintRow:i view:v dirty:dirty];
    NSRect r = [self frameOfOutlineCellAtRow:i];
    if (NSIsEmptyRect(r))
        return;
    CGFloat x = NSMidX(r), y = v.bounds.size.height / 2;
    NSBezierPath *p = [NSBezierPath bezierPath];
    if ([self isItemExpanded:[self itemAtRow:i]]) {
        [p moveToPoint:NSMakePoint(x - 4, y - 2)];
        [p lineToPoint:NSMakePoint(x + 4, y - 2)];
        [p lineToPoint:NSMakePoint(x, y + 3)];
    } else {
        [p moveToPoint:NSMakePoint(x - 2, y - 4)];
        [p lineToPoint:NSMakePoint(x + 3, y)];
        [p lineToPoint:NSMakePoint(x - 2, y + 4)];
    }
    [p closePath];
    [NSColor.darkGrayColor setFill];
    [p fill];
}
- (void)mouseDown:(NSEvent *)event {
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    NSInteger i = [self rowAtPoint:p];
    if (i >= 0 && NSPointInRect(p, [self frameOfOutlineCellAtRow:i])) {
        id item = [self itemAtRow:i];
        if ([self isItemExpanded:item])
            [self collapseItem:item];
        else
            [self expandItem:item];
        return;
    }
    [super mouseDown:event];
}
- (NSView *)mineViewForColumn:(NSTableColumn *)col row:(NSInteger)i {
    return [[self mineOutlineDelegate]
               respondsToSelector:@selector(outlineView:viewForTableColumn:item:)]
               ? [[self mineOutlineDelegate] outlineView:self
                                      viewForTableColumn:col
                                                    item:[self itemAtRow:i]]
               : nil;
}
- (void)mineDrawCellForColumn:(NSTableColumn *)col
                          row:(NSInteger)i
                         rect:(NSRect)rect
                         view:(NSView *)view {
    id item = [self itemAtRow:i];
    NSCell *prototype = [[self mineOutlineDelegate]
                            respondsToSelector:@selector(outlineView:dataCellForTableColumn:item:)]
                            ? [[self mineOutlineDelegate] outlineView:self
                                               dataCellForTableColumn:col
                                                                 item:item]
                            : nil;
    NSCell *cell = [[(prototype ?: col.dataCell) copy] autorelease];
    if ([[self mineOutlineSource]
            respondsToSelector:@selector(outlineView:objectValueForTableColumn:byItem:)])
        cell.objectValue = [[self mineOutlineSource] outlineView:self
                                       objectValueForTableColumn:col
                                                          byItem:item];
    if ([[self mineOutlineDelegate]
            respondsToSelector:@selector(outlineView:willDisplayCell:forTableColumn:item:)])
        [[self mineOutlineDelegate] outlineView:self
                                willDisplayCell:cell
                                 forTableColumn:col
                                           item:item];
    [cell drawWithFrame:rect inView:view];
}
- (BOOL)mineShouldSelectRow:(NSInteger)i {
    return ![[self mineOutlineDelegate]
               respondsToSelector:@selector(outlineView:shouldSelectItem:)] ||
           [[self mineOutlineDelegate] outlineView:self shouldSelectItem:[self itemAtRow:i]];
}
- (void)mineSelect:(NSIndexSet *)rows {
    if ([rows isEqualToIndexSet:self.selectedRowIndexes])
        return;
    [super mineSelect:rows];
    NSNotification *note =
        [NSNotification notificationWithName:NSOutlineViewSelectionDidChangeNotification
                                      object:self];
    [NSNotificationCenter.defaultCenter postNotification:note];
    if ([[self mineOutlineDelegate] respondsToSelector:@selector(outlineViewSelectionDidChange:)])
        [[self mineOutlineDelegate] outlineViewSelectionDidChange:note];
}
- (void)dealloc {
    [_dropItem release];
    [_items release];
    [_expanded release];
    [_outlineTableColumn release];
    [super dealloc];
}
@end
