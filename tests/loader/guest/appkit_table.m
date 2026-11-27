/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
#import <AppKit/NSClipView.h>
#import <AppKit/NSScroller.h>
#import <AppKit/NSTableColumn.h>
@interface TypeSelectionModel : NSObject <NSTableViewDataSource,NSTableViewDelegate,NSOutlineViewDataSource,NSOutlineViewDelegate>
@property BOOL deny;
@end
@implementation TypeSelectionModel
- (NSArray *)names { return @[@"Alpha",@"Amber",@"Beta",@"Gamma"]; }
- (NSInteger)numberOfRowsInTableView:(NSTableView *)view { return self.names.count; }
- (id)tableView:(NSTableView *)view objectValueForTableColumn:(NSTableColumn *)column row:(NSInteger)row { return self.names[row]; }
- (NSString *)tableView:(NSTableView *)view typeSelectStringForTableColumn:(NSTableColumn *)column row:(NSInteger)row { return row==2 ? @"Zulu" : nil; }
- (BOOL)tableView:(NSTableView *)view shouldTypeSelectForEvent:(NSEvent *)event withCurrentSearchString:(NSString *)search { return !_deny; }
- (NSInteger)outlineView:(NSOutlineView *)view numberOfChildrenOfItem:(id)item { return item ? 0 : self.names.count; }
- (id)outlineView:(NSOutlineView *)view child:(NSInteger)index ofItem:(id)item { return self.names[index]; }
- (BOOL)outlineView:(NSOutlineView *)view isItemExpandable:(id)item { return NO; }
- (id)outlineView:(NSOutlineView *)view objectValueForTableColumn:(NSTableColumn *)column byItem:(id)item { return item; }
- (NSString *)outlineView:(NSOutlineView *)view typeSelectStringForTableColumn:(NSTableColumn *)column item:(id)item { return [@"folder-" stringByAppendingString:item]; }
@end
@interface RangeSelectionModel : TypeSelectionModel
@end
@implementation RangeSelectionModel
- (NSInteger)tableView:(NSTableView *)view nextTypeSelectMatchFromRow:(NSInteger)start toRow:(NSInteger)end forString:(NSString *)search { return start<=3 && end>=3 && [search isEqual:@"x"] ? 3 : -1; }
@end
static NSEvent *typeKey(NSString *text,NSTimeInterval time,NSEventModifierFlags flags) {
    return [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:flags timestamp:time
        windowNumber:0 context:nil characters:text charactersIgnoringModifiers:text isARepeat:NO keyCode:0];
}
static void typeSelection(void) {
    TypeSelectionModel *model=[TypeSelectionModel new];
    NSTableView *table=[[NSTableView alloc]initWithFrame:NSMakeRect(0,0,120,100)];
    [table addTableColumn:[[NSTableColumn alloc]initWithIdentifier:@"names"]];table.dataSource=model;
    CHECK(table.allowsTypeSelect && [[table preparedCellAtColumn:0 row:1].stringValue isEqual:@"Amber"]);
    [table keyDown:typeKey(@"a",1,0)];CHECK(table.selectedRow==0);
    [table keyDown:typeKey(@"m",1.2,0)];CHECK(table.selectedRow==1);
    [table keyDown:typeKey(@"b",3,0)];CHECK(table.selectedRow==2);
    table.allowsTypeSelect=NO;[table keyDown:typeKey(@"g",5,0)];CHECK(table.selectedRow==2);
    table.allowsTypeSelect=YES;[table keyDown:typeKey(@"g",6,0)];CHECK(table.selectedRow==3);
    [table keyDown:typeKey(@"A",8,0)];CHECK(table.selectedRow==0);
    [table keyDown:typeKey(@"a",8.2,0)];CHECK(table.selectedRow==1);
    [table keyDown:typeKey(@"g",10,NSEventModifierFlagCommand)];CHECK(table.selectedRow==1);
    table.delegate=model;[table keyDown:typeKey(@"z",12,0)];CHECK(table.selectedRow==2);
    model.deny=YES;[table selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
    [table keyDown:typeKey(@"z",14,0)];CHECK(table.selectedRow==0);
    RangeSelectionModel *range=[RangeSelectionModel new];table.delegate=range;
    [table keyDown:typeKey(@"x",16,0)];CHECK(table.selectedRow==3);
    NSOutlineView *outline=[[NSOutlineView alloc]initWithFrame:NSMakeRect(0,0,120,100)];
    [outline addTableColumn:[[NSTableColumn alloc]initWithIdentifier:@"names"]];outline.dataSource=model;
    [outline keyDown:typeKey(@"b",1,0)];CHECK(outline.selectedRow==2);
    outline.delegate=model;[outline keyDown:typeKey(@"f",3,0)];CHECK(outline.selectedRow==3);
}
@interface TableModel : NSObject <NSTableViewDataSource, NSTableViewDelegate>
@property NSInteger count, created, reused, reads, changes, actions, revision;
@end
@implementation TableModel
- (NSInteger)numberOfRowsInTableView:(NSTableView *)v {
    return _count;
}
- (NSView *)tableView:(NSTableView *)v viewForTableColumn:(NSTableColumn *)c row:(NSInteger)i {
    if (![c.identifier isEqual:@"views"])
        return nil;
    NSTableCellView *cell = (id)[v makeViewWithIdentifier:@"item" owner:self];
    if (cell)
        _reused++;
    else {
        _created++;
        cell = [NSTableCellView new];
        cell.identifier = @"item";
    }
    cell.objectValue = @(i+_revision);
    return cell;
}
- (id)tableView:(NSTableView *)v objectValueForTableColumn:(NSTableColumn *)c row:(NSInteger)i {
    _reads++;
    return @(i);
}
- (BOOL)tableView:(NSTableView *)v shouldSelectRow:(NSInteger)i {
    return i != 4;
}
- (void)tableViewSelectionDidChange:(NSNotification *)n {
    CHECK([n.name isEqual:NSTableViewSelectionDidChangeNotification]);
    _changes++;
}
- (void)activate:(id)sender {
    _actions++;
}
@end
static NSEvent *click(NSWindow *w, NSView *v, NSPoint local, NSInteger count) {
    return [NSEvent mouseEventWithType:NSEventTypeLeftMouseDown
                              location:[v convertPoint:local toView:nil]
                         modifierFlags:0
                             timestamp:1
                          windowNumber:w.windowNumber
                               context:nil
                           eventNumber:1
                            clickCount:count
                              pressure:1];
}
static void fitLastColumn(void) {
    NSScrollView *scroll=[[NSScrollView alloc]initWithFrame:NSMakeRect(0,0,200,100)];
    NSTableView *table=[[NSTableView alloc]initWithFrame:NSMakeRect(0,0,500,50)];
    table.headerView=nil;
    NSTableColumn *first=[[NSTableColumn alloc]initWithIdentifier:@"fixed"];first.width=40;
    NSTableColumn *last=[[NSTableColumn alloc]initWithIdentifier:@"fill"];last.width=50;
    NSTableColumn *hidden=[[NSTableColumn alloc]initWithIdentifier:@"hidden"];hidden.width=300;hidden.hidden=YES;
    [table addTableColumn:first];[table addTableColumn:last];[table addTableColumn:hidden];scroll.documentView=table;
    [table sizeLastColumnToFit];
    CHECK(first.width==40 && last.width==154 && hidden.width==300 && NSWidth(table.frame)==200);
    CHECK(NSMinX([table rectOfColumn:1])==43 && NSMaxX([table rectOfColumn:1])==197);
    [scroll setFrameSize:NSMakeSize(100,100)];[table sizeLastColumnToFit];
    CHECK(first.width==40 && last.width==54 && NSWidth(table.frame)==100);
    last.minWidth=70;[table sizeLastColumnToFit];
    CHECK(last.width==70 && NSWidth(table.frame)==116);
    last.maxWidth=80;[scroll setFrameSize:NSMakeSize(300,100)];[table sizeLastColumnToFit];
    CHECK(last.width==80 && first.width==40 && NSWidth(table.frame)==300);
    first.hidden=last.hidden=YES;[table sizeLastColumnToFit];CHECK(hidden.width==300);
    NSTableView *detached=[[NSTableView alloc]initWithFrame:NSMakeRect(0,0,60,40)];
    [detached sizeLastColumnToFit];CHECK(NSWidth(detached.frame)==60);
}
static void autoresizeColumns(void) {
    NSTableView *table=[[NSTableView alloc]initWithFrame:NSMakeRect(0,0,206,50)];
    NSTableColumn *first=[[NSTableColumn alloc]initWithIdentifier:@"first"];
    NSTableColumn *last=[[NSTableColumn alloc]initWithIdentifier:@"last"];
    NSTableColumn *hidden=[[NSTableColumn alloc]initWithIdentifier:@"hidden"];
    first.width=80;last.width=120;hidden.width=300;hidden.hidden=YES;
    [table addTableColumn:first];[table addTableColumn:last];[table addTableColumn:hidden];
    CHECK(table.columnAutoresizingStyle==NSTableViewLastColumnOnlyAutoresizingStyle);
    first.resizingMask=NSTableColumnNoResizing;last.resizingMask=NSTableColumnAutoresizingMask;
    [table setFrameSize:NSMakeSize(306,50)];CHECK(first.width==80&&last.width==220&&hidden.width==300);
    last.resizingMask=NSTableColumnUserResizingMask;
    [table setFrameSize:NSMakeSize(356,50)];CHECK(first.width==80&&last.width==220);
    first.resizingMask=last.resizingMask=NSTableColumnAutoresizingMask;
    first.minWidth=20;first.maxWidth=100;last.minWidth=50;last.maxWidth=400;
    table.columnAutoresizingStyle=NSTableViewUniformColumnAutoresizingStyle;
    [table setFrameSize:NSMakeSize(416,50)];CHECK(first.width==100&&last.width==310);
    [table setFrameSize:NSMakeSize(176,50)];CHECK(first.width==20&&last.width==150);
    first.width=80;last.width=120;last.maxWidth=140;
    table.columnAutoresizingStyle=NSTableViewSequentialColumnAutoresizingStyle;
    [table setFrameSize:NSMakeSize(266,50)];CHECK(first.width==100&&last.width==140);
    first.width=80;last.width=120;
    table.columnAutoresizingStyle=NSTableViewReverseSequentialColumnAutoresizingStyle;
    [table setFrameSize:NSMakeSize(216,50)];CHECK(first.width==90&&last.width==120);
    table.columnAutoresizingStyle=NSTableViewFirstColumnOnlyAutoresizingStyle;
    [table setFrameSize:NSMakeSize(276,50)];CHECK(first.width==100&&last.width==120);
    table.columnAutoresizingStyle=NSTableViewNoColumnAutoresizing;
    [table setFrameSize:NSMakeSize(300,50)];CHECK(first.width==100&&last.width==120);
}
int main(void) {
    @try {
        @autoreleasepool {
            typeSelection();
            fitLastColumn();
            autoresizeColumns();
            NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 220, 140)
                                                      styleMask:0
                                                        backing:NSBackingStoreBuffered
                                                          defer:YES];
            w.releasedWhenClosed = NO;
            NSScrollView *scroll =
                [[NSScrollView alloc] initWithFrame:NSMakeRect(10, 10, 150, 100)];
            [w.contentView addSubview:scroll];
            scroll.hasVerticalScroller = scroll.hasHorizontalScroller = YES;
            scroll.autohidesScrollers = YES;
            NSTableView *table = [[NSTableView alloc] initWithFrame:NSZeroRect];
            NSTableColumn *views = [[NSTableColumn alloc] initWithIdentifier:@"views"],
                          *cells = [[NSTableColumn alloc] initWithIdentifier:@"cells"];
            views.width = 85;
            cells.width = 92;
            cells.title = @"Number";
            [table addTableColumn:views];
            [table addTableColumn:cells];
            TableModel *model = [TableModel new];
            model.count = 5000;
            table.dataSource = model;
            table.delegate = model;
            scroll.documentView = table;
            [scroll setFrameSize:NSMakeSize(150,8)];
            [scroll setFrameSize:NSMakeSize(150,100)];
            [table layout];
            CHECK(table.enclosingScrollView == scroll && table.headerView.superview == scroll);
            CHECK(NSEqualSizes(scroll.contentSize, NSMakeSize(135, 65)) &&
                  NSMinY(scroll.documentVisibleRect) == 0);
            CHECK(model.created > 0 && model.created <= 5 && table.subviews.count <= 5 &&
                  table.numberOfRows == 5000);
            CHECK([[table tableColumnWithIdentifier:@"cells"].title isEqual:@"Number"]);
            CHECK([table.headerView columnAtPoint:NSMakePoint(89, 8)] == 1);
            NSTableRowView *row = [table rowViewAtRow:1 makeIfNecessary:NO];
            CHECK(row != nil);
            [row drawRect:row.bounds];
            CHECK(model.reads == 1);
            [table scrollRowToVisible:123];
            [table scrollColumnToVisible:1];
            [table layout];
            CHECK(![table rowViewAtRow:1 makeIfNecessary:NO] && [table rowViewAtRow:123
                                                                    makeIfNecessary:NO]);
            CHECK(model.reused > 0 && model.created <= 5 && scroll.contentView.bounds.origin.x > 0);
            CHECK(table.headerView.bounds.origin.x == scroll.contentView.bounds.origin.x);
            NSTableCellView *shown = (id)[table viewAtColumn:0 row:123 makeIfNecessary:NO];
            CHECK([shown.objectValue integerValue] == 123);
            NSRange visible = [table rowsInRect:scroll.documentVisibleRect];
            CHECK(NSLocationInRange(123, visible) && visible.length <= 5);
            NSInteger keptRowIndex=visible.location==123 ? 124 : visible.location;
            NSTableCellView *unchanged=(id)[table viewAtColumn:0 row:keptRowIndex makeIfNecessary:NO];CHECK(unchanged);
            NSTableRowView *sameRow=[table rowViewAtRow:123 makeIfNecessary:NO];
            model.revision=10000;
            [table reloadDataForRowIndexes:[NSIndexSet indexSetWithIndex:123] columnIndexes:[NSIndexSet indexSetWithIndex:0]];
            [table layout];
            CHECK([[(NSTableCellView *)[table viewAtColumn:0 row:123 makeIfNecessary:NO] objectValue] integerValue]==10123);
            CHECK([table rowViewAtRow:123 makeIfNecessary:NO]==sameRow && table.numberOfRows==5000 && !table.numberOfSelectedRows);
            CHECK([table viewAtColumn:0 row:keptRowIndex makeIfNecessary:NO]==unchanged && [unchanged.objectValue integerValue]==keptRowIndex && model.created<=5);
            model.revision=0;
            table.allowsMultipleSelection = YES;
            [table selectRowIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(3, 3)]
                byExtendingSelection:NO];
            CHECK(table.numberOfSelectedRows == 2 && model.changes == 1 &&
                  ![table isRowSelected:4]);
            table.target = model;
            table.doubleAction = @selector(activate:);
            NSRect target = [table frameOfCellAtColumn:1 row:123];
            [w sendEvent:click(w, table, NSMakePoint(NSMinX(target) + 8, NSMidY(target)), 2)];
            CHECK(table.clickedRow == 123 && table.clickedColumn == 1 && table.selectedRow == 123 &&
                  model.actions == 1);
            [table deselectAll:nil];
            CHECK(!table.numberOfSelectedRows);
            [table selectRowIndexes:[NSIndexSet indexSetWithIndex:123] byExtendingSelection:NO];
            model.count = 2;
            [table reloadData];
            [table layout];
            CHECK(table.selectedRow == -1 && scroll.verticalScroller.hidden &&
                  scroll.contentView.bounds.origin.y == 0);
            table.headerView = nil;
            CHECK(scroll.contentSize.height == 85);
            cells.hidden = YES;
            CHECK(scroll.horizontalScroller.hidden &&
                  NSEqualSizes(scroll.contentSize, NSMakeSize(150, 100)));
            NSView *plain = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 80, 320)];
            scroll.documentView = plain;
            // Native clip installation starts at the document frame origin.
            CHECK(scroll.contentView.bounds.origin.y == 0);
            [plain scrollPoint:NSMakePoint(0, -100)];
            CHECK(scroll.contentView.bounds.origin.y == 0);
            NSScrollView *other = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 80, 64)];
            other.documentView = plain;
            CHECK(!scroll.documentView && other.contentView.bounds.origin.y == 0);
            [plain removeFromSuperview];
            CHECK(!other.documentView);
            [w close];
        }
    } @catch (NSException *e) {
        fprintf(stderr, "%s: %s\n", e.name.UTF8String, e.reason.UTF8String);
        return 1;
    }
    puts("appkit-table:scroll geometry visible row reuse headers selection cell drawing");
    return 0;
}
