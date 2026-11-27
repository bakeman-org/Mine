/* SPDX-License-Identifier: MIT -- authored archive, no application-specific behavior. */
#import <AppKit/AppKit.h>
#include <stdio.h>
#include <stdlib.h>
#define CHECK(x) do { if(!(x)){fprintf(stderr,"%s:%d: %s\n",__FILE__,__LINE__,#x);abort();} }while(0)
@interface TrayProbeOwner : NSObject
@property(retain) NSMutableDictionary *outlets;
@end
@implementation TrayProbeOwner
- (instancetype)init {if((self=[super init]))_outlets=[NSMutableDictionary new];return self;}
- (void)setValue:(id)value forUndefinedKey:(NSString*)key {if(value)_outlets[key]=value;}
- (id)valueForUndefinedKey:(NSString*)key {return _outlets[key];}
- (void)invoke:(id)sender {}
@end
static id ref(NSUInteger n){return @{@"CF$UID":@(n)};}
static id add(NSMutableArray *o,id value){[o addObject:value];return ref(o.count-1);}
static id type(NSMutableArray *o,NSString *name){return add(o,@{@"$classname":name,@"$classes":@[name,@"NSObject"]});}
static NSData *fixture(void){
    NSMutableArray *o=[NSMutableArray arrayWithObject:@"$null"];
    id array=type(o,@"NSArray"),outlet=type(o,@"NSNibOutletConnector"),action=type(o,@"NSNibControlConnector");
    id owner=add(o,@{@"$class":type(o,@"NSCustomObject"),@"NSClassName":@"TrayProbeOwner"});
    id itemType=type(o,@"NSMenuItem");
    id view=add(o,@{@"$class":type(o,@"NSView"),@"NSFrameSize":@"{123, 45}"});
    id custom=add(o,@{@"$class":itemType,@"NSTitle":@"A real custom view",@"NSUserInterfaceItemIdentifier":@"custom-view-item"});
    id separator=add(o,@{@"$class":itemType,@"NSTitle":@"",@"NSIsSeparator":@YES,@"NSIsDisabled":@YES});
    id disabled=add(o,@{@"$class":itemType,@"NSTitle":@"Disabled action",@"NSIsDisabled":@YES});
    id menu=add(o,@{@"$class":type(o,@"NSMenu"),@"NSTitle":@"Authored menu",@"NSNoAutoenable":@YES,
                   @"NSMenuItems":add(o,@{@"$class":array,@"NS.objects":@[custom,separator,disabled]})});
    NSMutableArray *links=[NSMutableArray array];
    for(NSArray *pair in @[@[@"menu",menu],@[@"customView",view],@[@"customItem",custom],@[@"separator",separator],@[@"disabled",disabled]])
        [links addObject:add(o,@{@"$class":outlet,@"NSSource":owner,@"NSDestination":pair[1],@"NSLabel":pair[0]})];
    [links addObject:add(o,@{@"$class":outlet,@"NSSource":custom,@"NSDestination":view,@"NSLabel":@"view"})];
    [links addObject:add(o,@{@"$class":action,@"NSSource":disabled,@"NSDestination":owner,@"NSLabel":@"invoke:"})];
    id graph=add(o,@{@"$class":type(o,@"NSIBObjectData"),@"NSRoot":owner,
                     @"NSTopLevelObjects":add(o,@{@"$class":array,@"NS.objects":@[menu,view]}),
                     @"NSConnections":add(o,@{@"$class":array,@"NS.objects":links})});
    return [NSPropertyListSerialization dataWithPropertyList:@{@"$archiver":@"NSKeyedArchiver",@"$version":@100000,@"$objects":o,@"$top":@{@"IB.objectdata":graph}}
                                                     format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
}
static void authored(void){
    NSNib *n=[[[NSNib alloc]initWithNibData:fixture() bundle:nil]autorelease];
    TrayProbeOwner *a=[[[TrayProbeOwner alloc]init]autorelease],*b=[[[TrayProbeOwner alloc]init]autorelease];NSArray *top=nil,*topB=nil;
    CHECK([n instantiateWithOwner:a topLevelObjects:&top] && [n instantiateWithOwner:b topLevelObjects:&topB]);
    NSMenu *menu=a.outlets[@"menu"];NSMenuItem *custom=a.outlets[@"customItem"],*separator=a.outlets[@"separator"],*disabled=a.outlets[@"disabled"];
    CHECK(top.count==2 && menu.numberOfItems==3 && menu==top[0]);
    CHECK(custom==menu.itemArray[0] && separator==menu.itemArray[1] && disabled==menu.itemArray[2]);
    CHECK([custom.identifier isEqual:@"custom-view-item"] && [custom conformsToProtocol:@protocol(NSUserInterfaceItemIdentification)]);
    CHECK(custom.menu==menu && separator.menu==menu && custom.view==a.outlets[@"customView"] && custom.view==top[1]);
    CHECK(menu!=b.outlets[@"menu"] && custom.view!=[b.outlets[@"customItem"] view]);
    CHECK(!menu.autoenablesItems && separator.separatorItem && !separator.enabled && !disabled.enabled);
    CHECK(menu.showsStateColumn);
    menu.showsStateColumn=NO;menu.minimumWidth=215;disabled.state=NSControlStateValueMixed;
    NSMenu *menuCopy=[[menu copy]autorelease];CHECK(!menuCopy.showsStateColumn && menuCopy.minimumWidth==215 && [menuCopy itemAtIndex:2].state==NSControlStateValueMixed);
    NSMenu *coded=[[[NSMenu alloc]initWithTitle:@"state column"]autorelease];coded.showsStateColumn=NO;coded.minimumWidth=215;
    NSMenuItem *codedItem=[coded addItemWithTitle:@"checked" action:NULL keyEquivalent:@"k"];codedItem.state=NSControlStateValueMixed;codedItem.indentationLevel=2;
    NSMutableString *identifier=[NSMutableString stringWithString:@"checked-item"];codedItem.identifier=identifier;[identifier appendString:@"-changed"];
    CHECK([codedItem.identifier isEqual:@"checked-item"] && [[(NSMenuItem *)[[codedItem copy]autorelease] identifier] isEqual:@"checked-item"]);
    NSData *encoded=[NSKeyedArchiver archivedDataWithRootObject:coded requiringSecureCoding:NO error:NULL];CHECK(encoded);
    NSMenu *decoded=[NSKeyedUnarchiver unarchiveObjectWithData:encoded];CHECK([decoded isKindOfClass:NSMenu.class] && !decoded.showsStateColumn && decoded.minimumWidth==215 && decoded.numberOfItems==1);
    CHECK([decoded itemAtIndex:0].state==NSControlStateValueMixed && [decoded itemAtIndex:0].indentationLevel==2 && [[decoded itemAtIndex:0].keyEquivalent isEqual:@"k"]);
    CHECK([[decoded itemAtIndex:0].identifier isEqual:@"checked-item"]);
    NSMenuItem *copy=[[separator copy]autorelease];CHECK(copy!=separator && copy.separatorItem && !copy.enabled && !copy.menu);
    [menu update];CHECK(!disabled.enabled && disabled.target==a && disabled.action==@selector(invoke:));
    menu.autoenablesItems=YES;[menu update];CHECK(disabled.enabled);
    puts("status-menu-metadata:authored identity real view outlet separators copy autoenable and explicit disabled preserved");
}
int main(void){@try{@autoreleasepool{[NSApplication sharedApplication];authored();}}
@catch(NSException*e){fprintf(stderr,"%s: %s\n",e.name.UTF8String,e.reason.UTF8String);return 1;}return 0;}
