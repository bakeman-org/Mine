/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
@interface NSGraphicsContext (OutlinePixels)
+ (instancetype)mineContextWithPixels:(uint32_t *)pixels width:(NSUInteger)width height:(NSUInteger)height;
@end
// A source-list subclass may expose its own controller while passing a private
// adapter to super. Internal outline requests must still go to that adapter.
@interface PlaylistOutline : NSOutlineView
@property NSUInteger reloads;
@property BOOL alwaysExpandRoot;
@end
@implementation PlaylistOutline
- (void)reloadData {
    ++_reloads;[super reloadData];
    if(_alwaysExpandRoot)[self expandItem:@"Playlist"];
}
- (id<NSOutlineViewDataSource>)dataSource {
    return nil;
}
- (id<NSOutlineViewDelegate>)delegate {
    return nil;
}
@end
@interface PlaylistTree : NSObject <NSOutlineViewDataSource, NSOutlineViewDelegate>
@end
@implementation PlaylistTree
- (NSArray *)children:(id)item {
    if (!item)
        return @[ @"Playlist", @"Devices" ];
    if ([item isEqual:@"Playlist"])
        return @[ @"Album", @"Single" ];
    if ([item isEqual:@"Album"])
        return @[ @"Track" ];
    return @[];
}
- (NSInteger)outlineView:(NSOutlineView *)v numberOfChildrenOfItem:(id)item {
    return [self children:item].count;
}
- (id)outlineView:(NSOutlineView *)v child:(NSInteger)i ofItem:(id)item {
    return [self children:item][i];
}
- (BOOL)outlineView:(NSOutlineView *)v isItemExpandable:(id)item {
    return [self children:item].count > 0;
}
- (NSView *)outlineView:(NSOutlineView *)v viewForTableColumn:(NSTableColumn *)col item:(id)item {
    return [NSTextField labelWithString:item];
}
@end
@interface GroupedTree : PlaylistTree
@end
@implementation GroupedTree
- (BOOL)outlineView:(NSOutlineView *)view isGroupItem:(id)item { return [view levelForItem:item]==0; }
- (CGFloat)outlineView:(NSOutlineView *)view heightOfRowByItem:(id)item {
    return [self outlineView:view isGroupItem:item] ? 15 : [item isEqual:@"Track"] ? 30 : 20;
}
- (BOOL)outlineView:(NSOutlineView *)view shouldShowOutlineCellForItem:(id)item {
    return ![self outlineView:view isGroupItem:item];
}
- (NSView *)outlineView:(NSOutlineView *)view viewForTableColumn:(NSTableColumn *)column item:(id)item {
    NSTableCellView *cell=[[[NSTableCellView alloc] initWithFrame:NSMakeRect(0,0,120,20)] autorelease];
    cell.textField=[NSTextField labelWithString:item];cell.textField.textColor=NSColor.blackColor;
    [cell addSubview:cell.textField];return cell;
}
@end
static void sourceListRows(void) {
    NSOutlineView *view=[[[PlaylistOutline alloc] initWithFrame:NSMakeRect(0,0,200,150)] autorelease];
    GroupedTree *tree=[[[GroupedTree alloc] init] autorelease];
    [view addTableColumn:[[[NSTableColumn alloc] initWithIdentifier:@"caption"] autorelease]];
    view.selectionHighlightStyle=NSTableViewSelectionHighlightStyleSourceList;
    view.dataSource=tree;view.delegate=tree;[view expandItem:@"Playlist" expandChildren:YES];
    CHECK(view.numberOfRows==5 && NSHeight(view.frame)==108);
    CHECK(NSHeight([view rectOfRow:0])==15 && NSMinY([view rectOfRow:2])==39 && NSHeight([view rectOfRow:2])==30);
    CHECK([view rowAtPoint:NSMakePoint(20,40)]==2 && [view rowAtPoint:NSMakePoint(20,71)]==3);
    NSRange visible=[view rowsInRect:NSMakeRect(0,40,200,20)];CHECK(visible.location==2 && visible.length==1);
    CHECK(NSIsEmptyRect([view frameOfOutlineCellAtRow:0]) && !NSIsEmptyRect([view frameOfOutlineCellAtRow:1]));
    CHECK([view rowViewAtRow:0 makeIfNecessary:YES].groupRowStyle);
    [view selectRowIndexes:[NSIndexSet indexSetWithIndex:1] byExtendingSelection:NO];
    NSTableRowView *row=[view rowViewAtRow:1 makeIfNecessary:YES];
    NSTableCellView *cell=(id)[view viewAtColumn:0 row:1 makeIfNecessary:YES];
    CHECK(row.selected && row.interiorBackgroundStyle==NSBackgroundStyleEmphasized &&
          cell.backgroundStyle==NSBackgroundStyleEmphasized && cell.textField.textColor.redComponent==1 &&
          cell.textField.textColor.greenComponent==1 && cell.textField.textColor.blueComponent==1);
    uint32_t *pixels=malloc(200*20*4);CHECK(pixels);
    for(NSUInteger i=0;i<200*20;++i)pixels[i]=0xffffffff;
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:[NSGraphicsContext mineContextWithPixels:pixels width:200 height:20]];
    [row drawRect:row.bounds];
    [NSGraphicsContext restoreGraphicsState];
    uint32_t selected=pixels[10*200+100];
    CHECK((selected>>24)==255 && (selected&255)>200 && ((selected>>16)&255)<30 && pixels[10*200]==0xffffffff);
    [view selectRowIndexes:[NSIndexSet indexSetWithIndex:2] byExtendingSelection:NO];
    CHECK(!row.selected && cell.backgroundStyle==NSBackgroundStyleNormal && !cell.textField.textColor.redComponent &&
          !cell.textField.textColor.greenComponent && !cell.textField.textColor.blueComponent);
    view.selectionHighlightStyle=NSTableViewSelectionHighlightStyleNone;
    CHECK([view rowViewAtRow:2 makeIfNecessary:YES].interiorBackgroundStyle==NSBackgroundStyleNormal);
}
int main(void) {
    @autoreleasepool {
        sourceListRows();
        NSOutlineView *v =
            [[[PlaylistOutline alloc] initWithFrame:NSMakeRect(0, 0, 200, 150)] autorelease];
        PlaylistTree *data = [[[PlaylistTree alloc] init] autorelease];
        [v addTableColumn:[[[NSTableColumn alloc] initWithIdentifier:@"title"] autorelease]];
        v.dataSource = data;
        v.delegate = data;
        CHECK(v.numberOfRows == 2);
        CHECK(v.autoresizesOutlineColumn && v.outlineTableColumn.width==100);
        [v selectRowIndexes:[NSIndexSet indexSetWithIndex:1] byExtendingSelection:NO];
        [v expandItem:@"Playlist" expandChildren:YES];
        CHECK(v.numberOfRows == 5 && [v rowForItem:@"Track"] == 2 && [v levelForRow:2] == 2);
        CHECK(v.outlineTableColumn.width==132);
        CHECK([[v parentForItem:@"Track"] isEqual:@"Album"] && v.selectedRow == 4);
        CHECK([[(NSTextField *)[v viewAtColumn:0 row:2
                               makeIfNecessary:YES] stringValue] isEqual:@"Track"]);
        CHECK([v frameOfCellAtColumn:0 row:2].origin.x > [v frameOfCellAtColumn:0 row:1].origin.x);
        [v collapseItem:@"Playlist"];
        CHECK(v.numberOfRows == 2 && v.selectedRow == 1 && [v rowForItem:@"Track"] == -1);
        CHECK(v.outlineTableColumn.width==100);
        [v expandItem:@"Playlist"];
        CHECK([v isItemExpanded:@"Album"] && v.numberOfRows == 5);
        [v collapseItem:nil collapseChildren:YES];
        [v expandItem:@"Playlist"];
        CHECK(v.numberOfRows == 4 && [v levelForItem:@"Album"] == 1);
        CGFloat width=v.outlineTableColumn.width;v.autoresizesOutlineColumn=NO;
        [v expandItem:@"Album"];CHECK(v.numberOfRows==5 && v.outlineTableColumn.width==width);
        [v collapseItem:@"Playlist"];CHECK(v.numberOfRows==2 && v.outlineTableColumn.width==width);
        PlaylistOutline *autoView=(id)v;NSUInteger reloads=autoView.reloads;
        autoView.alwaysExpandRoot=YES;[autoView reloadData];
        CHECK([v isItemExpanded:@"Playlist"] && autoView.reloads==reloads+2);
        [v expandItem:@"Playlist"];CHECK(autoView.reloads==reloads+2);
    }
    puts("outline:playlist hierarchy selection disclosure and view cells");
    return 0;
}
