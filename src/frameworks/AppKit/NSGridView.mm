/* SPDX-License-Identifier: MIT */
#import "../Foundation/FoundationPrivate.h"
#import "AppKitPrivate.h"
#include <algorithm>
#include <cmath>
#include <unordered_map>
#include <vector>

const CGFloat NSGridViewSizeForContent = -1;
@interface NSGridView ()
- (void)mineUpdateGrid;
@end
@interface NSGridRow () {
@public __weak NSGridView *_grid;
    NSMutableArray *_cells;
}
@end
@interface NSGridColumn () {
@public __weak NSGridView *_grid;
}
@end
@interface NSGridCell () {
@public __weak NSGridRow *_row;
    __weak NSGridColumn *_column;
    __weak NSGridCell *_mergedInto;
}
@end

static void checkIndex(NSInteger index, NSUInteger count) {
    if (index < 0 || (NSUInteger)index >= count) mineRaise(NSRangeException,@"Grid index out of range");
}

@implementation NSGridCell
+ (NSView *)emptyContentView {
    static NSView *view;
    @synchronized(self) { if (!view) view = [[NSView alloc] initWithFrame:NSZeroRect]; }
    return view;
}
- (NSGridRow *)row { return _row; }
- (NSGridColumn *)column { return _column; }
- (void)setContentView:(NSView *)view {
    if (view == NSGridCell.emptyContentView) view = nil;
    if (view && ![view isKindOfClass:NSView.class]) mineRaise(NSInvalidArgumentException,@"Invalid grid cell view");
    if (view == _contentView) return;
    NSGridView *grid = _row.gridView;
    NSGridCell *prior = view.superview == grid ? [grid cellForView:view] : nil;
    if (prior != self && prior.contentView == view) prior.contentView = nil;
    [view retain];
    if (_contentView.superview == grid) [_contentView removeFromSuperview];
    [_contentView release]; _contentView = view;
    if (view) [grid addSubview:view];
    [grid mineUpdateGrid];
}
- (void)setCustomPlacementConstraints:(NSArray *)constraints {
    NSArray *copy = [constraints copy];
    [NSLayoutConstraint deactivateConstraints:_customPlacementConstraints];
    [_customPlacementConstraints release]; _customPlacementConstraints = copy;
    if (_row.gridView && !_mergedInto) [NSLayoutConstraint activateConstraints:copy];
    [_row.gridView mineUpdateGrid];
}
- (void)setXPlacement:(NSGridCellPlacement)value { _xPlacement = value; [_row.gridView mineUpdateGrid]; }
- (void)setYPlacement:(NSGridCellPlacement)value { _yPlacement = value; [_row.gridView mineUpdateGrid]; }
- (void)setRowAlignment:(NSGridRowAlignment)value { _rowAlignment = value; [_row.gridView mineUpdateGrid]; }
- (void)dealloc { [_contentView release]; [_customPlacementConstraints release]; [super dealloc]; }
@end

@implementation NSGridRow
- (instancetype)init {
    if ((self = [super init])) { _height = NSGridViewSizeForContent; _cells = [NSMutableArray new]; }
    return self;
}
- (NSGridView *)gridView { return _grid; }
- (NSInteger)numberOfCells { return _cells.count; }
- (NSGridCell *)cellAtIndex:(NSInteger)index { checkIndex(index,_cells.count); return _cells[index]; }
- (void)mergeCellsInRange:(NSRange)range {
    NSInteger row = [_grid indexOfRow:self];
    if (row != (NSInteger)NSNotFound) [_grid mergeCellsInHorizontalRange:range verticalRange:NSMakeRange(row,1)];
}
- (void)setHeight:(CGFloat)value { if (std::isfinite(value)) { _height = value; [_grid mineUpdateGrid]; } }
- (void)setTopPadding:(CGFloat)value { if (std::isfinite(value)) { _topPadding = value; [_grid mineUpdateGrid]; } }
- (void)setBottomPadding:(CGFloat)value { if (std::isfinite(value)) { _bottomPadding = value; [_grid mineUpdateGrid]; } }
- (void)setHidden:(BOOL)value { _hidden = !!value; [_grid mineUpdateGrid]; }
- (void)setYPlacement:(NSGridCellPlacement)value { _yPlacement = value; [_grid mineUpdateGrid]; }
- (void)setRowAlignment:(NSGridRowAlignment)value { _rowAlignment = value; [_grid mineUpdateGrid]; }
- (void)dealloc { [_cells release]; [super dealloc]; }
@end

@implementation NSGridColumn
- (instancetype)init { if ((self = [super init])) _width = NSGridViewSizeForContent; return self; }
- (NSGridView *)gridView { return _grid; }
- (NSInteger)numberOfCells { return _grid.numberOfRows; }
- (NSGridCell *)cellAtIndex:(NSInteger)index { return [_grid cellAtColumnIndex:[_grid indexOfColumn:self] rowIndex:index]; }
- (void)mergeCellsInRange:(NSRange)range {
    NSInteger column = [_grid indexOfColumn:self];
    if (column != (NSInteger)NSNotFound) [_grid mergeCellsInHorizontalRange:NSMakeRange(column,1) verticalRange:range];
}
- (void)setWidth:(CGFloat)value { if (std::isfinite(value)) { _width = value; [_grid mineUpdateGrid]; } }
- (void)setLeadingPadding:(CGFloat)value { if (std::isfinite(value)) { _leadingPadding = value; [_grid mineUpdateGrid]; } }
- (void)setTrailingPadding:(CGFloat)value { if (std::isfinite(value)) { _trailingPadding = value; [_grid mineUpdateGrid]; } }
- (void)setHidden:(BOOL)value { _hidden = !!value; [_grid mineUpdateGrid]; }
- (void)setXPlacement:(NSGridCellPlacement)value { _xPlacement = value; [_grid mineUpdateGrid]; }
@end

static NSSize naturalSize(NSView *view) {
    NSSize size = view.intrinsicContentSize;
    NSSize frame = view.frame.size;
    if (size.width < 0) size.width = frame.width;
    if (size.height < 0) size.height = frame.height;
    return size;
}

struct Axis { CGFloat offset = 0, size = 0, before = 0, after = 0; bool hidden = false, fit = true; };
static CGFloat positionAxis(std::vector<Axis> &axis, CGFloat spacing) {
    CGFloat position = 0;
    bool seen = false;
    for (Axis &item : axis) {
        if (item.hidden) continue;
        if (seen) position += spacing;
        position += item.before;
        item.offset = position;
        position += item.size + item.after;
        seen = true;
    }
    return position;
}
static void place(CGFloat &offset, CGFloat &size, CGFloat requested, NSGridCellPlacement mode, bool reverse) {
    if (mode == NSGridCellPlacementFill) return;
    CGFloat usable = std::min(requested,size);
    if (mode == NSGridCellPlacementCenter) offset += (size-usable)/2;
    else if ((mode == NSGridCellPlacementTrailing) != reverse) offset += size-usable;
    size = usable;
}
struct GridSpan { NSUInteger left, top, right, bottom; };

@implementation NSGridView {
    NSMutableArray<NSGridRow *> *_rows;
    NSMutableArray<NSGridColumn *> *_columns;
}
+ (instancetype)gridViewWithNumberOfColumns:(NSInteger)columns rows:(NSInteger)rows {
    if (columns < 0 || rows < 0) mineRaise(NSInvalidArgumentException,@"Invalid grid dimensions");
    NSGridView *grid = [[[self alloc] initWithFrame:NSZeroRect] autorelease];
    for (NSInteger i=0;i<columns;++i) [grid addColumnWithViews:nil];
    for (NSInteger i=0;i<rows;++i) [grid addRowWithViews:nil];
    return grid;
}
+ (instancetype)gridViewWithViews:(NSArray *)rows {
    NSGridView *grid = [[[self alloc] initWithFrame:NSZeroRect] autorelease];
    for (NSArray *views in rows) [grid addRowWithViews:views];
    return grid;
}
- (instancetype)initWithFrame:(NSRect)rect {
    if ((self = [super initWithFrame:rect])) {
        _rows = [NSMutableArray new]; _columns = [NSMutableArray new];
        _columnSpacing = _rowSpacing = 8;
        _xPlacement = NSGridCellPlacementLeading; _yPlacement = NSGridCellPlacementCenter;
        _rowAlignment = NSGridRowAlignmentFirstBaseline;
    }
    return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [super initWithCoder:coder])) {
        if (!_rows) { _rows = [NSMutableArray new]; _columns = [NSMutableArray new]; }
        if ([coder containsValueForKey:@"NSColumnSpacing"]) self.columnSpacing = [coder decodeDoubleForKey:@"NSColumnSpacing"];
        if ([coder containsValueForKey:@"NSRowSpacing"]) self.rowSpacing = [coder decodeDoubleForKey:@"NSRowSpacing"];
        NSArray *rows = [coder decodeObjectForKey:@"NSGridViews"];
        for (id views in rows) if ([views isKindOfClass:NSArray.class]) [self addRowWithViews:views];
    }
    return self;
}
- (BOOL)isFlipped { return YES; }
- (void)mineUpdateGrid { self.needsLayout = YES; [self invalidateIntrinsicContentSize]; }
- (void)setRowSpacing:(CGFloat)value { if (std::isfinite(value)) { _rowSpacing = value; [self mineUpdateGrid]; } }
- (void)setColumnSpacing:(CGFloat)value { if (std::isfinite(value)) { _columnSpacing = value; [self mineUpdateGrid]; } }
- (void)setXPlacement:(NSGridCellPlacement)value { _xPlacement = value; [self mineUpdateGrid]; }
- (void)setYPlacement:(NSGridCellPlacement)value { _yPlacement = value; [self mineUpdateGrid]; }
- (void)setRowAlignment:(NSGridRowAlignment)value { _rowAlignment = value; [self mineUpdateGrid]; }
- (NSInteger)numberOfRows { return _rows.count; }
- (NSInteger)numberOfColumns { return _columns.count; }
- (NSGridRow *)rowAtIndex:(NSInteger)index { checkIndex(index,_rows.count); return _rows[index]; }
- (NSGridColumn *)columnAtIndex:(NSInteger)index { checkIndex(index,_columns.count); return _columns[index]; }
- (NSInteger)indexOfRow:(NSGridRow *)row { return [_rows indexOfObjectIdenticalTo:row]; }
- (NSInteger)indexOfColumn:(NSGridColumn *)column { return [_columns indexOfObjectIdenticalTo:column]; }
- (NSGridCell *)cellAtColumnIndex:(NSInteger)column rowIndex:(NSInteger)row { return [[self rowAtIndex:row] cellAtIndex:column]; }
- (NSGridCell *)cellForView:(NSView *)view {
    if (!view) return nil;
    for (NSGridRow *row in _rows)
        for (NSGridCell *cell in row->_cells)
            if (cell.contentView && (view == cell.contentView || [view isDescendantOf:cell.contentView])) return cell;
    return nil;
}
- (NSGridCell *)mineCell:(NSGridRow *)row column:(NSGridColumn *)column {
    NSGridCell *cell = [[NSGridCell new] autorelease]; cell->_row = row; cell->_column = column; return cell;
}
- (NSGridRow *)addRowWithViews:(NSArray *)views { return [self insertRowAtIndex:_rows.count withViews:views]; }
- (NSGridRow *)insertRowAtIndex:(NSInteger)index withViews:(NSArray *)views {
    checkIndex(index,_rows.count+1);
    while (_columns.count < views.count) [self addColumnWithViews:nil];
    NSGridRow *row = [[NSGridRow new] autorelease]; row->_grid = self;
    [_rows insertObject:row atIndex:index];
    for (NSUInteger i=0;i<_columns.count;++i) [row->_cells addObject:[self mineCell:row column:_columns[i]]];
    for (NSUInteger i=0;i<views.count;++i) [(NSGridCell *)row->_cells[i] setContentView:views[i]];
    [self mineUpdateGrid]; return row;
}
- (NSGridColumn *)addColumnWithViews:(NSArray *)views { return [self insertColumnAtIndex:_columns.count withViews:views]; }
- (NSGridColumn *)insertColumnAtIndex:(NSInteger)index withViews:(NSArray *)views {
    checkIndex(index,_columns.count+1);
    while (_rows.count < views.count) [self addRowWithViews:nil];
    NSGridColumn *column = [[NSGridColumn new] autorelease]; column->_grid = self;
    [_columns insertObject:column atIndex:index];
    for (NSUInteger i=0;i<_rows.count;++i) {
        NSGridRow *row = _rows[i]; NSGridCell *cell = [self mineCell:row column:column];
        [row->_cells insertObject:cell atIndex:index];
        if (i<views.count) cell.contentView = views[i];
    }
    [self mineUpdateGrid]; return column;
}
- (void)removeRowAtIndex:(NSInteger)index {
    NSGridRow *row = [self rowAtIndex:index];
    for (NSGridCell *cell in row->_cells) { cell.customPlacementConstraints = nil; cell.contentView = nil; }
    row->_grid = nil; [_rows removeObjectAtIndex:index]; [self mineUpdateGrid];
}
- (void)removeColumnAtIndex:(NSInteger)index {
    NSGridColumn *column = [self columnAtIndex:index];
    for (NSGridRow *row in _rows) {
        NSGridCell *cell = row->_cells[index]; cell.customPlacementConstraints = nil; cell.contentView = nil;
        [row->_cells removeObjectAtIndex:index];
    }
    column->_grid = nil; [_columns removeObjectAtIndex:index]; [self mineUpdateGrid];
}
static void move(NSMutableArray *items, NSInteger from, NSInteger to) {
    checkIndex(from,items.count); checkIndex(to,items.count);
    id item = [items[from] retain]; [items removeObjectAtIndex:from]; [items insertObject:item atIndex:to]; [item release];
}
- (void)moveRowAtIndex:(NSInteger)from toIndex:(NSInteger)to { move(_rows,from,to); [self mineUpdateGrid]; }
- (void)moveColumnAtIndex:(NSInteger)from toIndex:(NSInteger)to {
    move(_columns,from,to);
    for (NSGridRow *row in _rows) move(row->_cells,from,to);
    [self mineUpdateGrid];
}
- (void)mergeCellsInHorizontalRange:(NSRange)columns verticalRange:(NSRange)rows {
    if (!columns.length || columns.location >= _columns.count || columns.length > _columns.count-columns.location ||
        !rows.length || rows.location >= _rows.count || rows.length > _rows.count-rows.location)
        mineRaise(NSRangeException,@"Invalid grid merge range");
    NSGridCell *anchor = [self cellAtColumnIndex:columns.location rowIndex:rows.location];
    for (NSUInteger y=rows.location;y<NSMaxRange(rows);++y)
        for (NSUInteger x=columns.location;x<NSMaxRange(columns);++x) {
            NSGridCell *cell = [self cellAtColumnIndex:x rowIndex:y];
            if (cell == anchor) { cell->_mergedInto = nil; continue; }
            cell.customPlacementConstraints = nil; cell.contentView = nil; cell->_mergedInto = anchor;
        }
    [self mineUpdateGrid];
}
- (NSSize)mineArrange:(BOOL)layout {
    std::vector<Axis> cols(_columns.count), rows(_rows.count);
    std::vector<CGFloat> firstBaseline(rows.size()), lastBaseline(rows.size());
    for (NSUInteger x=0;x<cols.size();++x) {
        NSGridColumn *col = _columns[x]; cols[x] = {0,std::max(col.width,0.),col.leadingPadding,col.trailingPadding,(bool)col.hidden,col.width<0};
    }
    for (NSUInteger y=0;y<rows.size();++y) {
        NSGridRow *row = _rows[y]; rows[y] = {0,std::max(row.height,0.),row.topPadding,row.bottomPadding,(bool)row.hidden,row.height<0};
        if (row.hidden) continue;
        for (NSUInteger x=0;x<cols.size();++x) {
            NSGridCell *cell = row->_cells[x]; NSView *view = cell.contentView;
            if (!view || cell->_mergedInto || cols[x].hidden) continue;
            NSSize size = naturalSize(view);
            if (cols[x].fit) cols[x].size = std::max(cols[x].size,size.width);
            if (rows[y].fit) rows[y].size = std::max(rows[y].size,size.height);
            firstBaseline[y] = std::max(firstBaseline[y],view.firstBaselineOffsetFromTop);
            lastBaseline[y] = std::max(lastBaseline[y],view.lastBaselineOffsetFromBottom);
        }
    }
    NSSize needed = NSMakeSize(positionAxis(cols,_columnSpacing),positionAxis(rows,_rowSpacing));
    if (!layout) return needed;
    std::unordered_map<NSGridCell *,GridSpan> merged;
    for (NSUInteger y=0;y<rows.size();++y) for (NSUInteger x=0;x<cols.size();++x) {
        NSGridCell *cell = [self cellAtColumnIndex:x rowIndex:y];
        NSGridCell *anchor = cell->_mergedInto;
        if (!anchor || cols[x].hidden || rows[y].hidden) continue;
        auto [found, inserted] = merged.try_emplace(anchor,GridSpan{x,y,x,y});
        if (!inserted) {
            auto &span = found->second;
            span.left=std::min(span.left,x); span.right=std::max(span.right,x);
            span.top=std::min(span.top,y); span.bottom=std::max(span.bottom,y);
        }
    }
    bool rtl = self.userInterfaceLayoutDirection == NSUserInterfaceLayoutDirectionRightToLeft;
    NSRect bounds = self.bounds;
    for (NSUInteger y=0;y<rows.size();++y) for (NSUInteger x=0;x<cols.size();++x) {
        NSGridCell *cell = [self cellAtColumnIndex:x rowIndex:y];
        NSView *view = cell.contentView;
        if (!view) continue;
        view.hidden = rows[y].hidden || cols[x].hidden || cell->_mergedInto != nil;
        if (view.hidden) continue;
        CGFloat left=cols[x].offset, top=rows[y].offset, width=cols[x].size, height=rows[y].size;
        if (auto i=merged.find(cell); i!=merged.end()) {
            auto &span = i->second;
            NSUInteger right=std::max(span.right,x), bottom=std::max(span.bottom,y);
            left=cols[std::min(span.left,x)].offset; top=rows[std::min(span.top,y)].offset;
            width=cols[right].offset+cols[right].size-left;
            height=rows[bottom].offset+rows[bottom].size-top;
        }
        NSSize natural = naturalSize(view);
        NSGridCellPlacement horizontal = cell.xPlacement ?: (cell.column.xPlacement ?: _xPlacement);
        NSGridCellPlacement vertical = cell.yPlacement ?: (cell.row.yPlacement ?: _yPlacement);
        if (rtl) left = bounds.size.width-left-width;
        if (horizontal != NSGridCellPlacementNone) place(left,width,natural.width,horizontal,rtl);
        else { left = view.frame.origin.x-bounds.origin.x; width = view.frame.size.width; }
        if (vertical != NSGridCellPlacementNone) {
            NSGridRowAlignment baseline = cell.rowAlignment ?: (cell.row.rowAlignment ?: _rowAlignment);
            CGFloat rowTop = top, rowHeight = height;
            place(top,height,natural.height,vertical,false);
            if (vertical != NSGridCellPlacementFill && baseline == NSGridRowAlignmentFirstBaseline && view.firstBaselineOffsetFromTop>0)
                top = rowTop+std::clamp(firstBaseline[y]-view.firstBaselineOffsetFromTop,0.,rowHeight-height);
            else if (vertical != NSGridCellPlacementFill && baseline == NSGridRowAlignmentLastBaseline && view.lastBaselineOffsetFromBottom>0)
                top = rowTop+std::clamp(rowHeight-height-lastBaseline[y]+view.lastBaselineOffsetFromBottom,0.,rowHeight-height);
        } else { top = view.frame.origin.y-bounds.origin.y; height = view.frame.size.height; }
        view.frame = NSMakeRect(bounds.origin.x+left,bounds.origin.y+top,width,height);
    }
    return needed;
}
- (NSSize)intrinsicContentSize { return [self mineArrange:NO]; }
- (void)layout { [super layout]; [self mineArrange:YES]; }
- (void)dealloc { [_rows release]; [_columns release]; [super dealloc]; }
@end
