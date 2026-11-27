/* SPDX-License-Identifier: MIT */
#import <AppKit/AppKit.h>
#include <stdio.h>
#include <stdlib.h>
static unsigned checks;
#define CHECK(...) do{++checks;if(!(__VA_ARGS__)){fprintf(stderr,"array-controller:%d: %s\n",__LINE__,#__VA_ARGS__);abort();}}while(0)
@interface NSTableColumn (MineArrayControllerTest)
- (NSArray *)mineBoundValues;
- (id)mineBoundObjectAtRow:(NSInteger)row;
@end
@interface NSTableView (MineArrayControllerTest)
- (void)mineDrawCellForColumn:(NSTableColumn *)column row:(NSInteger)row rect:(NSRect)rect view:(NSView *)view;
@end
@interface Row : NSObject
@property(copy) NSString *displayKey,*displayValue;
@end
@implementation Row
- (void)dealloc {[_displayKey release];[_displayValue release];[super dealloc];}
@end
static Row *row(NSString *key,NSString *value){Row *r=[[[Row alloc]init]autorelease];r.displayKey=key;r.displayValue=value;return r;}
@interface Owner : NSObject
@property(copy) NSArray *systemProfileInformationArray;
@property BOOL shouldAskAboutProfile,shouldSendProfile;
@property(copy) NSString *promptDescription;
@property(retain) NSImage *icon;
@property(retain) NSMutableDictionary *outlets;
@end
@implementation Owner
- (instancetype)init {if((self=[super init]))_outlets=[NSMutableDictionary new];return self;}
- (void)setValue:(id)value forUndefinedKey:(NSString *)key {if(value)_outlets[key]=value;else [_outlets removeObjectForKey:key];}
- (id)valueForUndefinedKey:(NSString *)key {return _outlets[key];}
- (void)dealloc {[_systemProfileInformationArray release];[_promptDescription release];[_icon release];[_outlets release];[super dealloc];}
@end
@interface Counter : NSObject
@property NSUInteger count;
@property(copy) NSDictionary *lastChange;
@end
@implementation Counter
- (void)observeValueForKeyPath:(NSString *)path ofObject:(id)object change:(NSDictionary *)change context:(void *)context {++_count;self.lastChange=change;}
- (void)dealloc {[_lastChange release];[super dealloc];}
@end
@interface Editor : NSObject <NSEditor>
@property BOOL allow;
@property NSUInteger commits,discards;
@end
@implementation Editor
- (BOOL)commitEditing {++_commits;return _allow;}
- (void)discardEditing {++_discards;}
@end
static NSMutableArray *drawn;
static NSUInteger rowDeaths;
@interface TrackedRow : Row
@end
@implementation TrackedRow
- (void)dealloc {++rowDeaths;[super dealloc];}
@end
@interface RecordingCell : NSTextFieldCell
@end
@implementation RecordingCell
- (void)drawWithFrame:(NSRect)frame inView:(NSView *)view {[drawn addObject:self.objectValue ?: NSNull.null];}
@end
@interface Source : NSObject <NSTableViewDataSource>
@end
@implementation Source
- (NSInteger)numberOfRowsInTableView:(NSTableView *)table {return 1;}
- (id)tableView:(NSTableView *)table objectValueForTableColumn:(NSTableColumn *)column row:(NSInteger)row {return @"source";}
@end

static void behavior(void){
    Row *a=row(@"OS",@"Tahoe"),*b=row(@"CPU",@"Intel"),*c=row(@"Memory",nil);
    Owner *owner=[[[Owner alloc]init]autorelease];owner.systemProfileInformationArray=@[a,b,c];
    NSArrayController *controller=[[[NSArrayController alloc]init]autorelease];
    [controller bind:@"contentArray" toObject:owner withKeyPath:@"systemProfileInformationArray" options:nil];
    CHECK(controller.arrangedObjects.count==3 && controller.arrangedObjects[0]==a);
    CHECK([[controller valueForKeyPath:@"arrangedObjects.displayValue"] isEqual:@[@"Tahoe",@"Intel",NSNull.null]]);
    NSTableView *table=[[[NSTableView alloc]initWithFrame:NSMakeRect(0,0,300,100)]autorelease];
    NSTableColumn *keys=[[[NSTableColumn alloc]initWithIdentifier:nil]autorelease],*values=[[[NSTableColumn alloc]initWithIdentifier:nil]autorelease];
    [table addTableColumn:keys];[table addTableColumn:values];
    [keys bind:NSValueBinding toObject:controller withKeyPath:@"arrangedObjects.displayKey" options:nil];
    [values bind:NSValueBinding toObject:controller withKeyPath:@"arrangedObjects.displayValue" options:nil];
    CHECK(table.numberOfRows==3 && !table.dataSource);
    CHECK([[keys mineBoundObjectAtRow:1]isEqual:@"CPU"] && [[values mineBoundObjectAtRow:1]isEqual:@"Intel"]);
    CHECK(![values mineBoundObjectAtRow:2]);
    CHECK([keys infoForBinding:NSValueBinding][NSObservedObjectKey]==controller);
    CHECK([[keys infoForBinding:NSValueBinding][NSObservedKeyPathKey]isEqual:@"arrangedObjects.displayKey"]);
    keys.dataCell=[[[RecordingCell alloc]init]autorelease];values.dataCell=[[[RecordingCell alloc]init]autorelease];
    [table mineDrawCellForColumn:keys row:1 rect:NSZeroRect view:table];[table mineDrawCellForColumn:values row:2 rect:NSZeroRect view:table];
    CHECK([drawn isEqual:@[@"CPU",NSNull.null]]);[drawn removeAllObjects];
    Counter *counter=[[[Counter alloc]init]autorelease];
    [controller addObserver:counter forKeyPath:@"arrangedObjects.displayValue" options:NSKeyValueObservingOptionOld|NSKeyValueObservingOptionNew context:NULL];
    a.displayValue=@"Updated";CHECK(counter.count>0 && [[values mineBoundObjectAtRow:0]isEqual:@"Updated"]);
    CHECK([counter.lastChange[NSKeyValueChangeOldKey]isEqual:@[@"Tahoe",@"Intel",NSNull.null]]);
    CHECK([counter.lastChange[NSKeyValueChangeNewKey]isEqual:@[@"Updated",@"Intel",NSNull.null]]);
    NSUInteger before=counter.count;
    Row *d=row(@"Disk",@"SSD");owner.systemProfileInformationArray=@[d,b];
    CHECK(table.numberOfRows==2 && controller.arrangedObjects[0]==d && [[values mineBoundObjectAtRow:0]isEqual:@"SSD"]);
    before=counter.count;a.displayValue=@"Detached";CHECK(counter.count==before);
    d.displayValue=@"NVMe";CHECK(counter.count>before && [[values mineBoundObjectAtRow:0]isEqual:@"NVMe"]);
    CHECK([controller setSelectionIndex:1] && controller.selectedObjects[0]==b);
    owner.systemProfileInformationArray=@[b,d];CHECK(controller.selectionIndex==0 && controller.selectedObjects[0]==b);
    controller.selectsInsertedObjects=YES;[controller insertObject:a atArrangedObjectIndex:1];
    CHECK(table.numberOfRows==3 && controller.selectionIndex==1 && controller.selectedObjects[0]==a);
    CHECK(owner.systemProfileInformationArray.count==3 && owner.systemProfileInformationArray[1]==a);
    [controller removeObject:a];CHECK(table.numberOfRows==2 && !controller.selectedObjects.count);
    controller.avoidsEmptySelection=YES;CHECK(controller.selectionIndex==0);
    CHECK([controller setSelectionIndex:NSNotFound] && controller.selectionIndex==0);
    controller.avoidsEmptySelection=NO;CHECK([controller setSelectionIndex:NSNotFound] && !controller.selectedObjects.count);
    Editor *editor=[[[Editor alloc]init]autorelease];[controller objectDidBeginEditing:editor];
    CHECK(controller.editing && ![controller setSelectionIndex:1] && controller.selectionIndex==NSNotFound);
    NSArray *saved=controller.arrangedObjects;[controller addObject:a];CHECK([saved isEqual:controller.arrangedObjects]);
    editor.allow=YES;CHECK([controller setSelectionIndex:1] && controller.selectionIndex==1 && editor.commits>=3);
    [controller discardEditing];CHECK(editor.discards==1);[controller objectDidEndEditing:editor];CHECK(!controller.editing);
    controller.editable=NO;[controller addObject:a];CHECK(controller.arrangedObjects.count==2 && !controller.canAdd && !controller.canRemove);
    controller.editable=YES;
    [controller removeObserver:counter forKeyPath:@"arrangedObjects.displayValue"];
    [keys unbind:NSValueBinding];[values unbind:NSValueBinding];CHECK(![keys infoForBinding:NSValueBinding] && table.numberOfRows==0);
    before=counter.count;d.displayValue=@"Unbound";CHECK(counter.count==before);
    [controller unbind:@"contentArray"];owner.systemProfileInformationArray=@[a];CHECK(controller.arrangedObjects.count==2);
    /* A real data source retains precedence over bound-column fallback. */
    [values bind:NSValueBinding toObject:controller withKeyPath:@"arrangedObjects.displayValue" options:nil];
    Source *source=[[[Source alloc]init]autorelease];table.dataSource=source;[table reloadData];CHECK(table.numberOfRows==1);
    [table mineDrawCellForColumn:values row:0 rect:NSZeroRect view:table];CHECK([drawn isEqual:@[@"source"]]);[drawn removeAllObjects];[values unbind:NSValueBinding];
    table.dataSource=nil;
    /* One column alone must refresh row count on its initial binding callback. */
    NSTableView *single=[[[NSTableView alloc]initWithFrame:NSZeroRect]autorelease];
    NSTableColumn *only=[[[NSTableColumn alloc]initWithIdentifier:@"only"]autorelease];[single addTableColumn:only];
    [only bind:NSValueBinding toObject:controller withKeyPath:@"arrangedObjects.displayValue" options:nil];
    CHECK(single.numberOfRows==2);[only unbind:NSValueBinding];CHECK(single.numberOfRows==0);
    /* Foundation dictionaries require explicit KVO for in-place mutations. */
    NSMutableDictionary *dictionary=[NSMutableDictionary dictionaryWithDictionary:@{@"displayKey":@"Mode",@"displayValue":@"Before"}];
    controller.contentArray=@[dictionary];[values bind:NSValueBinding toObject:controller withKeyPath:@"arrangedObjects.displayValue" options:nil];
    [dictionary willChangeValueForKey:@"displayValue"];dictionary[@"displayValue"]=@"After";[dictionary didChangeValueForKey:@"displayValue"];
    CHECK([[values mineBoundObjectAtRow:0]isEqual:@"After"]);
    controller.contentArray=nil;CHECK(table.numberOfRows==0 && !controller.arrangedObjects.count);[values unbind:NSValueBinding];
    /* Releasing a controller detaches row observations and releases row storage. */
    NSUInteger deaths=rowDeaths;
    TrackedRow *tracked=[TrackedRow new];tracked.displayValue=@"tracked";
    Counter *watch=[Counter new];
    @autoreleasepool {
        NSArrayController *temporary=[[NSArrayController alloc]initWithContent:@[tracked]];
        [temporary addObserver:watch forKeyPath:@"arrangedObjects.displayValue" options:0 context:NULL];
        [temporary release];
    }
    /* KVO weak loads may be autoreleased; test after their pool has drained. */
    tracked.displayValue=@"after controller dealloc";CHECK(watch.count==0);
    [watch release];[tracked release];
    CHECK(rowDeaths==deaths+1);
    /* NSObjectController uses the existing editor registry and owns content. */
    NSObjectController *object=[[[NSObjectController alloc]initWithContent:a]autorelease];CHECK(object.selectedObjects[0]==a && object.canRemove);
    [object removeObject:a];CHECK(!object.content);[object add:nil];CHECK([object.content isKindOfClass:NSMutableDictionary.class]);
}
static id ref(NSUInteger n){return @{@"CF$UID":@(n)};}
static id add(NSMutableArray *objects,id value){id uid=ref(objects.count);[objects addObject:value];return uid;}
static id type(NSMutableArray *objects,NSString *name){return add(objects,@{@"$classname":name,@"$classes":@[name,@"NSObject"]});}
static NSData *fixture(void){
    /* Authored independently. Two nil-identifier columns, no datasource, and
     * three real archived bindings exercise the original failing graph shape. */
    NSMutableArray *objects=[NSMutableArray arrayWithObject:@"$null"];
    id array=type(objects,@"NSArray"),connector=type(objects,@"NSNibBindingConnector"),outlet=type(objects,@"NSNibOutletConnector");
    id owner=add(objects,@{@"$class":type(objects,@"NSCustomObject"),@"NSClassName":@"Owner"});
    id controllerClass=add(objects,@{@"$classname":@"NSArrayController",@"$classes":@[@"NSArrayController",@"NSObjectController",@"NSController",@"NSObject"]});
    id controller=add(objects,@{@"$class":controllerClass,@"NSDeclaredKeys":add(objects,@{@"$class":array,@"NS.objects":@[@"displayKey",@"displayValue"]})});
    id keyColumn=add(objects,@{@"$class":type(objects,@"NSTableColumn"),@"NSWidth":@110});
    id valueColumn=add(objects,@{@"$class":type(objects,@"NSTableColumn"),@"NSWidth":@180});
    id table=add(objects,@{@"$class":type(objects,@"NSTableView"),@"NSFrame":@"{{0, 0}, {300, 100}}",@"NSTableColumns":add(objects,@{@"$class":array,@"NS.objects":@[keyColumn,valueColumn]})});
    NSMutableArray *links=[NSMutableArray array];
    [links addObject:add(objects,@{@"$class":outlet,@"NSSource":owner,@"NSDestination":table,@"NSLabel":@"profileTableView"})];
    for(NSArray *pair in @[@[keyColumn,@"arrangedObjects.displayKey"],@[valueColumn,@"arrangedObjects.displayValue"]])
        [links addObject:add(objects,@{@"$class":connector,@"NSNibBindingConnectorVersion":@2,@"NSSource":pair[0],@"NSDestination":controller,@"NSBinding":NSValueBinding,@"NSKeyPath":pair[1]})];
    [links addObject:add(objects,@{@"$class":connector,@"NSNibBindingConnectorVersion":@2,@"NSSource":controller,@"NSDestination":owner,@"NSBinding":@"contentArray",@"NSKeyPath":@"systemProfileInformationArray"})];
    id graph=add(objects,@{@"$class":type(objects,@"NSIBObjectData"),@"NSRoot":owner,@"NSTopLevelObjects":add(objects,@{@"$class":array,@"NS.objects":@[table,controller]}),@"NSConnections":add(objects,@{@"$class":array,@"NS.objects":links})});
    return [NSPropertyListSerialization dataWithPropertyList:@{@"$archiver":@"NSKeyedArchiver",@"$version":@100000,@"$objects":objects,@"$top":@{@"IB.objectdata":graph}} format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
}
static void archivedBindings(NSData *data,NSBundle *bundle,BOOL original){
    Owner *owner=[[[Owner alloc]init]autorelease];owner.shouldAskAboutProfile=YES;owner.promptDescription=@"Test update permission";
    owner.systemProfileInformationArray=@[@{@"displayKey":@"OS",@"displayValue":@"Tahoe"},@{@"displayKey":@"CPU",@"displayValue":@"Intel"}];
    NSNib *nib=[[[NSNib alloc]initWithNibData:data bundle:bundle]autorelease];NSArray *top=nil;
    CHECK([nib instantiateWithOwner:owner topLevelObjects:&top]);
    NSTableView *table=owner.outlets[@"profileTableView"];CHECK(table && table.tableColumns.count==2 && !table.dataSource && table.numberOfRows==2);
    NSArrayController *controller=nil;
    for(NSTableColumn *column in table.tableColumns){
        NSDictionary *binding=[column infoForBinding:NSValueBinding];CHECK([binding[NSObservedObjectKey]isKindOfClass:NSArrayController.class]);controller=binding[NSObservedObjectKey];
        CHECK([[column mineBoundValues]count]==2);column.dataCell=[[[RecordingCell alloc]init]autorelease];
        [table mineDrawCellForColumn:column row:0 rect:NSZeroRect view:table];
    }
    CHECK([drawn isEqual:@[@"OS",@"Tahoe"]]);[drawn removeAllObjects];
    CHECK([controller infoForBinding:@"contentArray"][NSObservedObjectKey]==owner);
    owner.systemProfileInformationArray=@[@{@"displayKey":@"Memory",@"displayValue":@"16 GB"}];
    CHECK(table.numberOfRows==1 && [[table.tableColumns[0] mineBoundObjectAtRow:0]isEqual:@"Memory"] && [[table.tableColumns[1]mineBoundObjectAtRow:0]isEqual:@"16 GB"]);
    if(original)fprintf(stderr,"original-sparkle: top=%lu rows=%ld datasource=nil column0=%s column1=%s\n",(unsigned long)top.count,(long)table.numberOfRows,[[table.tableColumns[0]infoForBinding:NSValueBinding][NSObservedKeyPathKey]UTF8String],[[table.tableColumns[1]infoForBinding:NSValueBinding][NSObservedKeyPathKey]UTF8String]);
    for(NSTableColumn *column in table.tableColumns)[column unbind:NSValueBinding];[controller unbind:@"contentArray"];
    /* Other genuine owner bindings are also disconnected before teardown. */
    for(id object in owner.outlets.allValues)for(NSString *name in @[NSValueBinding,NSHiddenBinding])if([object infoForBinding:name])[object unbind:name];
    NSWindow *window=owner.outlets[@"window"];window.releasedWhenClosed=NO;[window close];
}
int main(int argc,char **argv){@try{@autoreleasepool{
    [NSApplication sharedApplication];drawn=[NSMutableArray new];behavior();archivedBindings(fixture(),nil,NO);
    /* Optional private original-app acceptance; normal regression needs no app. */
    if(argc==3)archivedBindings([NSData dataWithContentsOfFile:[NSString stringWithUTF8String:argv[1]]],[NSBundle bundleWithPath:[NSString stringWithUTF8String:argv[2]]],YES);
    puts("array-controller:ordered content selection editor-veto child-KVO old-new detach lifetime column values and archived bindings");[drawn release];return 0;
}}@catch(NSException *e){fprintf(stderr,"exception:%s:%s\n",e.name.UTF8String,e.reason.UTF8String);return 2;}}
