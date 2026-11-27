/* SPDX-License-Identifier: MIT -- authored nib collaborator precedence probe. */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
@interface TableOwner : NSObject <NSTableViewDataSource,NSTableViewDelegate>
@property(retain) NSTableView *table;
@property NSInteger rows,calls,awakenings;
@property BOOL expectSelf,awakeSawFinal;
@end
@implementation TableOwner
- (NSInteger)numberOfRowsInTableView:(NSTableView *)table { ++_calls; return _rows; }
- (id)tableView:(NSTableView *)table objectValueForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    return [NSString stringWithFormat:@"%@-%ld",column.identifier,(long)row];
}
- (void)awakeFromNib { ++_awakenings; _awakeSawFinal=_table && ((_table.dataSource==self)==_expectSelf) && ((_table.delegate==self)==_expectSelf); }
- (void)dealloc { [_table release];[super dealloc]; }
@end
static id ref(NSUInteger i){return @{@"CF$UID":@(i)};}
static id add(NSMutableArray *objects,id value){id r=ref(objects.count);[objects addObject:value];return r;}
static id cls(NSMutableArray *objects,NSString *name){return add(objects,@{@"$classname":name,@"$classes":@[name,@"NSObject"]});}
static NSData *nibData(BOOL recordHasSource,BOOL connector) {
    NSMutableArray *o=[NSMutableArray arrayWithObject:@"$null"];
    id array=cls(o,@"NSArray"),custom=cls(o,@"NSCustomObject"),outlet=cls(o,@"NSNibOutletConnector");
    id owner=add(o,@{@"$class":custom,@"NSClassName":@"TableOwner"});
    id fallback=add(o,@{@"$class":custom,@"NSClassName":@"TableOwner"});
    NSMutableDictionary *record=[@{@"$class":cls(o,@"NSTableView"),@"NSFrameSize":@"{300, 100}",
        @"NSDataSource":recordHasSource?fallback:ref(0),@"NSDelegate":recordHasSource?fallback:ref(0)} mutableCopy];
    id table=add(o,record);NSMutableArray *columns=[NSMutableArray array];
    for(NSString *name in @[@"action",@"shortcut"])
        [columns addObject:add(o,@{@"$class":cls(o,@"NSTableColumn"),@"NSIdentifier":name})];
    record[@"NSTableColumns"]=add(o,@{@"$class":array,@"NS.objects":columns});[record release];
    NSMutableArray *connections=[NSMutableArray arrayWithObject:add(o,@{@"$class":outlet,@"NSSource":owner,@"NSDestination":table,@"NSLabel":@"table"})];
    if(connector)for(NSString *label in @[@"dataSource",@"delegate"])
        [connections addObject:add(o,@{@"$class":outlet,@"NSSource":table,@"NSDestination":owner,@"NSLabel":label})];
    id top=add(o,@{@"$class":array,@"NS.objects":@[table,fallback]});
    id cons=add(o,@{@"$class":array,@"NS.objects":connections});
    id graph=add(o,@{@"$class":cls(o,@"NSIBObjectData"),@"NSRoot":owner,@"NSTopLevelObjects":top,@"NSConnections":cons});
    return [NSPropertyListSerialization dataWithPropertyList:@{@"$archiver":@"NSKeyedArchiver",@"$version":@100000,@"$objects":o,@"$top":@{@"IB.objectdata":graph}} format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
}
int main(void){@autoreleasepool {
    for(NSUInteger record=0;record<2;record++)for(NSUInteger connector=0;connector<2;connector++) {
        TableOwner *owner=[[[TableOwner alloc]init]autorelease];owner.rows=3;owner.expectSelf=connector;
        NSNib *nib=[[[NSNib alloc]initWithNibData:nibData(record,connector) bundle:nil]autorelease];NSArray *top=nil;
        CHECK([nib instantiateWithOwner:owner topLevelObjects:&top]);CHECK(top.count==2 && owner.table==top[0]);
        TableOwner *fallback=top[1];fallback.rows=5;
        id expected=connector?owner:(record?fallback:nil);
        CHECK(owner.table.dataSource==expected && owner.table.delegate==expected);
        CHECK(owner.awakenings==1 && owner.awakeSawFinal);[owner.table reloadData];
        CHECK(owner.table.numberOfRows==(connector?3:record?5:0));
        if(expected)for(NSTableColumn *column in owner.table.tableColumns) {
            id value=[expected tableView:owner.table objectValueForTableColumn:column row:1];
            CHECK(([value isEqual:[NSString stringWithFormat:@"%@-1",column.identifier]]));
        }
    }
}puts("table-collaborators:record defaults then explicit outlets before awake real datasource rows and values");return 0;}
