/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
#include "nib_resources_png.h"
@interface TemplateCell : NSTableCellView
@property NSInteger awakenings;
@end
@implementation TemplateCell
- (void)awakeFromNib { CHECK(self.textField && self.imageView);++_awakenings; }
@end
@interface TemplateOwner : NSObject <NSTableViewDataSource,NSTableViewDelegate>
@property(retain) TemplateCell *cell;
@property NSInteger awakenings,actions;
@end
@implementation TemplateOwner
- (void)awakeFromNib { ++_awakenings; }
- (void)activate:(id)sender { ++_actions; }
- (NSInteger)numberOfRowsInTableView:(NSTableView *)table { return 1; }
- (NSView *)tableView:(NSTableView *)table viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    TemplateCell *cell=(id)[table makeViewWithIdentifier:@"Row" owner:self];cell.objectValue=@(row);return cell;
}
- (void)dealloc { [_cell release];[super dealloc]; }
@end
static id append(NSMutableArray *objects,id value) { id ref=@{@"CF$UID":@(objects.count)};[objects addObject:value];return ref; }
static id type(NSMutableArray *objects,NSString *name) { return append(objects,@{@"$classname":name,@"$classes":@[name,@"NSObject"]}); }
static id array(NSMutableArray *objects,NSArray *refs) { return append(objects,@{@"$class":type(objects,@"NSArray"),@"NS.objects":refs}); }
static NSData *archive(NSMutableArray *objects,id root) {
    return [NSPropertyListSerialization dataWithPropertyList:@{@"$archiver":@"NSKeyedArchiver",@"$version":@100000,
        @"$objects":objects,@"$top":@{@"IB.objectdata":root}} format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
}
static id outlet(NSMutableArray *objects,id source,id destination,NSString *label) {
    return append(objects,@{@"$class":type(objects,@"NSNibOutletConnector"),@"NSSource":source,@"NSDestination":destination,@"NSLabel":label});
}
static NSData *cellNib(void) {
    NSMutableArray *objects=[NSMutableArray arrayWithObject:@"$null"];
    id owner=append(objects,@{@"$class":type(objects,@"NSCustomObject"),@"NSClassName":@"TemplateOwner"});
    NSMutableDictionary *record=[@{@"$class":type(objects,@"TemplateCell"),@"NSFrame":@"{{0, 0}, {180, 24}}",@"NSReuseIdentifierKey":@"Row"} mutableCopy];
    id root=append(objects,record);
    id textCell=append(objects,@{@"$class":type(objects,@"NSTextFieldCell"),@"NSContents":@"Template label"});
    id text=append(objects,@{@"$class":type(objects,@"NSTextField"),@"NSFrame":@"{{0, 0}, {20, 12}}",@"NSCell":textCell,@"NSDoNotTranslateAutoresizingMask":@YES});
    id resource=append(objects,@{@"$class":type(objects,@"NSCustomResource"),@"NSClassName":@"NSImage",@"NSResourceName":@"template-image"});
    id imageCell=append(objects,@{@"$class":type(objects,@"NSImageCell"),@"NSContents":resource});
    id image=append(objects,@{@"$class":type(objects,@"NSImageView"),@"NSFrame":@"{{150, 0}, {24, 24}}",@"NSCell":imageCell});
    id button=append(objects,@{@"$class":type(objects,@"NSButton"),@"NSFrame":@"{{130, 0}, {20, 20}}"});
    record[@"NSSubviews"]=array(objects,@[text,image,button]);
    NSMutableArray *constraints=[NSMutableArray array];
    for(NSNumber *attribute in @[@(NSLayoutAttributeLeft),@(NSLayoutAttributeBottom),@(NSLayoutAttributeWidth)])
        [constraints addObject:append(objects,@{@"$class":type(objects,@"NSLayoutConstraint"),@"NSFirstItem":text,@"NSSecondItem":root,
            @"NSFirstAttribute":attribute,@"NSSecondAttribute":attribute,@"NSMultiplier":attribute.integerValue==NSLayoutAttributeWidth ? @.5 : @1,
            @"NSConstant":attribute.integerValue==NSLayoutAttributeLeft ? @4 : attribute.integerValue==NSLayoutAttributeBottom ? @-3 : @-4})];
    [constraints addObject:append(objects,@{@"$class":type(objects,@"NSLayoutConstraint"),@"NSFirstItem":text,@"NSFirstAttribute":@(NSLayoutAttributeHeight),@"NSConstant":@12})];
    record[@"NSViewConstraints"]=array(objects,constraints);
    id extra=append(objects,@{@"$class":type(objects,@"NSView"),@"NSReuseIdentifierKey":@"Extra",@"NSFrame":@"{{0, 0}, {4, 4}}"});
    id action=append(objects,@{@"$class":type(objects,@"NSNibControlConnector"),@"NSSource":button,@"NSDestination":owner,@"NSLabel":@"activate:"});
    id connections=array(objects,@[outlet(objects,root,text,@"textField"),outlet(objects,root,image,@"imageView"),outlet(objects,owner,root,@"cell"),action]);
    id graph=append(objects,@{@"$class":type(objects,@"NSIBObjectData"),@"NSRoot":owner,@"NSTopLevelObjects":array(objects,@[root,extra]),@"NSConnections":connections});
    [record release];return archive(objects,graph);
}
static NSData *tableNib(NSData *payload) {
    NSMutableArray *objects=[NSMutableArray arrayWithObject:@"$null"];
    id nested=append(objects,@{@"$class":type(objects,@"NSNib"),@"NSNibFileData":append(objects,payload),@"NSNibFileIsKeyed":@YES,
        @"NSNibFileUseParentBundle":@YES,@"NSNibFileImageBlobs":array(objects,@[]),@"NSNibFileSoundBlobs":array(objects,@[])});
    id templates=append(objects,@{@"$class":type(objects,@"NSDictionary"),@"NS.keys":@[append(objects,@"Row")],@"NS.objects":@[nested]});
    id column=append(objects,@{@"$class":type(objects,@"NSTableColumn"),@"NSIdentifier":@"Row",@"NSWidth":@180});
    id table=append(objects,@{@"$class":type(objects,@"NSTableView"),@"NSFrame":@"{{0, 0}, {180, 24}}",
        @"NSTableColumns":array(objects,@[column]),@"NSTableViewArchivedReusableViewsKey":templates});
    return archive(objects,append(objects,@{@"$class":type(objects,@"NSIBObjectData"),@"NSTopLevelObjects":array(objects,@[table])}));
}
int main(void) {
    @autoreleasepool {
        NSString *root=[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
        NSString *bundlePath=[root stringByAppendingPathComponent:@"Templates.bundle"],*resources=[bundlePath stringByAppendingPathComponent:@"Contents/Resources"];
        NSFileManager *fm=NSFileManager.defaultManager;
        @try {
            CHECK([fm createDirectoryAtPath:resources withIntermediateDirectories:YES attributes:nil error:NULL]);
            CHECK([@{@"CFBundleIdentifier":@"org.mine.table-templates"} writeToFile:[bundlePath stringByAppendingPathComponent:@"Contents/Info.plist"] atomically:YES]);
            CHECK([[NSData dataWithBytes:resource_png length:sizeof(resource_png)] writeToFile:[resources stringByAppendingPathComponent:@"template-image.png"] atomically:YES]);
            NSBundle *bundle=[NSBundle bundleWithPath:bundlePath];NSData *payload=cellNib();
            NSNib *outer=[[[NSNib alloc] initWithNibData:tableNib(payload) bundle:bundle] autorelease];NSArray *objects=nil;
            CHECK([outer instantiateWithOwner:nil topLevelObjects:&objects] && objects.count==1);
            NSTableView *table=objects[0];TemplateOwner *one=[[[TemplateOwner alloc] init] autorelease],*two=[[[TemplateOwner alloc] init] autorelease];
            TemplateCell *a=(id)[table makeViewWithIdentifier:@"Row" owner:one],*b=(id)[table makeViewWithIdentifier:@"Row" owner:two];
            CHECK(a && b && a!=b && a.textField!=b.textField && a.imageView!=b.imageView && one.cell==a && two.cell==b);
            CHECK([a.identifier isEqual:@"Row"] && a.awakenings==1 && one.awakenings==1 && b.awakenings==1);
            CHECK([a.textField.stringValue isEqual:@"Template label"] && a.imageView.image.valid && NSEqualSizes(a.imageView.image.size,NSMakeSize(32,32)));
            a.textField.stringValue=@"Changed";CHECK([b.textField.stringValue isEqual:@"Template label"]);
            [a layoutSubtreeIfNeeded];CHECK(NSEqualRects(a.textField.frame,NSMakeRect(4,3,86,12)));
            [a setFrameSize:NSMakeSize(200,28)];[a layoutSubtreeIfNeeded];CHECK(NSEqualRects(a.textField.frame,NSMakeRect(4,3,96,12)));
            [(NSButton *)a.subviews[2] performClick:nil];CHECK(one.actions==1 && !two.actions);
            NSNib *registered=[[[NSNib alloc] initWithNibData:payload bundle:bundle] autorelease];
            [table registerNib:registered forIdentifier:@"Extra"];NSDictionary *snapshot=table.registeredNibsByIdentifier;
            CHECK(snapshot[@"Extra"]==registered && [[table makeViewWithIdentifier:@"Extra" owner:nil].identifier isEqual:@"Extra"]);
            [table registerNib:nil forIdentifier:@"Extra"];CHECK(snapshot.count==1 && !table.registeredNibsByIdentifier && ![table makeViewWithIdentifier:@"Extra" owner:nil]);
            CHECK(![table makeViewWithIdentifier:@"Missing" owner:nil]);
            table.dataSource=one;table.delegate=one;
            TemplateCell *shown=(id)[table viewAtColumn:0 row:0 makeIfNecessary:YES];CHECK(shown);
            NSInteger awoken=shown.awakenings,ownerAwoken=one.awakenings;[table reloadData];
            CHECK([table viewAtColumn:0 row:0 makeIfNecessary:YES]==shown && shown.awakenings==awoken+1 && one.awakenings==ownerAwoken+1);
        } @finally { [fm removeItemAtPath:root error:NULL]; }
    }
    puts("table-templates:embedded nib factory distinct outlets actions constraints parent bundle and reuse");return 0;
}
