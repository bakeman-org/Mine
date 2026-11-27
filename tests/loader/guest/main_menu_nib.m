/* SPDX-License-Identifier: MIT -- named-menu archive registration and dispatch. */
#import <AppKit/AppKit.h>
#include <stdio.h>
#include <stdlib.h>
#define CHECK(v) do {if(!(v)){fprintf(stderr,"main-menu-nib:%d:%s\n",__LINE__,#v);abort();}}while(0)
@interface MenuFixtureOwner : NSObject
@property NSUInteger plainCalls,shiftedCalls,validations,awakes;
@property BOOL allowShift,awakeSawConnectedMenu,awakeSawConnectedHelp;
@end
@implementation MenuFixtureOwner
- (void)awakeFromNib {
    ++_awakes;
    _awakeSawConnectedMenu=NSApp.mainMenu.numberOfItems==2 && [NSApp.mainMenu itemAtIndex:0].target==self &&
        [NSApp.mainMenu itemAtIndex:1].target==self;
    _awakeSawConnectedHelp=NSApp.helpMenu.numberOfItems==2 && [NSApp.helpMenu itemAtIndex:0].target==self &&
        [NSApp.helpMenu itemAtIndex:1].target==self;
}
- (void)plain:(id)sender { CHECK([sender isKindOfClass:NSMenuItem.class]);++_plainCalls; }
- (void)shifted:(id)sender { CHECK([sender isKindOfClass:NSMenuItem.class]);++_shiftedCalls; }
- (BOOL)validateMenuItem:(NSMenuItem *)item {
    ++_validations;
    return item.action!=@selector(shifted:) || _allowShift;
}
@end
static NSDictionary *ref(NSUInteger n) { return @{@"CF$UID":@(n)}; }
static id add(NSMutableArray *objects,id value) { [objects addObject:value];return ref(objects.count-1); }
static id type(NSMutableArray *objects,NSString *name) {
    return add(objects,@{@"$classname":name,@"$classes":@[name,@"NSObject"]});
}
static id array(NSMutableArray *objects,id cls,NSArray *values) {
    return add(objects,@{@"NS.objects":values,@"$class":cls});
}
static NSData *menuModel(NSString *name, NSString *title, BOOL helpOutlet) {
    NSMutableArray *objects=[NSMutableArray arrayWithObject:@"$null"];
    id arrays=type(objects,@"NSArray"),custom=type(objects,@"NSCustomObject");
    id owner=add(objects,@{@"NSClassName":add(objects,@"MenuFixtureOwner"),@"$class":custom});
    id menus=type(objects,@"NSMenu"),items=type(objects,@"NSMenuItem");
    id connectors=type(objects,@"NSNibControlConnector"),graphs=type(objects,@"NSIBObjectData");
    NSMutableDictionary *menu=[NSMutableDictionary dictionaryWithDictionary:@{
        @"NSTitle":add(objects,title),@"NSName":add(objects,name),@"$class":menus}];
    id main=add(objects,menu);
    id plain=add(objects,@{@"NSTitle":add(objects,@"Plain action"),@"NSKeyEquiv":add(objects,@"o"),
                          @"NSKeyEquivModMask":@(NSEventModifierFlagCommand),@"$class":items});
    id shifted=add(objects,@{@"NSTitle":add(objects,@"Shift action"),@"NSKeyEquiv":add(objects,@"O"),
                            @"NSKeyEquivModMask":@(NSEventModifierFlagCommand),@"$class":items});
    menu[@"NSMenuItems"]=array(objects,arrays,@[plain,shifted]);
    id one=add(objects,@{@"NSSource":plain,@"NSDestination":owner,@"NSLabel":add(objects,@"plain:"),@"$class":connectors});
    id two=add(objects,@{@"NSSource":shifted,@"NSDestination":owner,@"NSLabel":add(objects,@"shifted:"),@"$class":connectors});
    NSMutableArray *connections=[NSMutableArray arrayWithObjects:one,two,nil];
    if (helpOutlet) {
        id app=add(objects,@{@"NSClassName":add(objects,@"NSApplication"),@"$class":custom});
        id outlets=type(objects,@"NSNibOutletConnector");
        [connections addObject:add(objects,@{@"NSSource":app,@"NSDestination":main,
            @"NSLabel":add(objects,@"helpMenu"),@"$class":outlets})];
    }
    id graph=add(objects,@{@"NSRoot":owner,@"NSTopLevelObjects":array(objects,arrays,@[main]),
        @"NSObjectsKeys":array(objects,arrays,@[main,plain,shifted]),
        @"NSObjectsValues":array(objects,arrays,@[owner,main,main]),
        @"NSConnections":array(objects,arrays,connections),@"NSVisibleWindows":array(objects,arrays,@[]),@"$class":graphs});
    return [NSPropertyListSerialization dataWithPropertyList:@{@"$archiver":@"NSKeyedArchiver",@"$version":@100000,
        @"$objects":objects,@"$top":@{@"IB.objectdata":graph}} format:NSPropertyListXMLFormat_v1_0 options:0 error:NULL];
}
static NSData *model(NSString *name) { return menuModel(name,@"Authored Commands",NO); }
static void helpMenuChecks(void) {
    // An explicit Help menu is a retained object even when it is off the menu
    // bar. Setting it neither adds items nor changes the authored main menu.
    NSApplication *isolated=[NSApplication new];
    CHECK(isolated.helpMenu==nil);
    NSMenu *bar=[[NSMenu alloc]initWithTitle:@"Commands"];
    isolated.mainMenu=bar;
    __weak NSMenu *first;
    __weak NSMenu *second;
    @autoreleasepool {
        NSMenu *one=[[NSMenu alloc]initWithTitle:@"帮助"];
        first=one;
        isolated.helpMenu=one;
        [one release];
        CHECK(first && isolated.helpMenu==first && isolated.mainMenu==bar);
        CHECK(bar.numberOfItems==0 && first.numberOfItems==0);
        isolated.helpMenu=isolated.helpMenu;
        CHECK(first && isolated.helpMenu==first);
    }
    @autoreleasepool {
        NSMenu *two=[[NSMenu alloc]initWithTitle:@"دليل"];
        second=two;
        isolated.helpMenu=two;
        [two release];
        CHECK(!first && second && isolated.helpMenu==second);
    }
    isolated.helpMenu=nil;
    CHECK(!second && isolated.helpMenu==nil && isolated.mainMenu==bar);
    __weak NSMenu *atDealloc;
    @autoreleasepool {
        NSMenu *last=[[NSMenu alloc]initWithTitle:@"Manual"];
        atDealloc=last;isolated.helpMenu=last;[last release];
    }
    @autoreleasepool { CHECK(atDealloc); }
    [isolated release];CHECK(!atDealloc);[bar release];

    NSMenu *previousMain=[NSApp.mainMenu retain],*previousHelp=[NSApp.helpMenu retain];
    NSMenu *main=[[NSMenu alloc]initWithTitle:@"Authored bar"];
    NSMenuItem *heading=[main addItemWithTitle:@"Help" action:NULL keyEquivalent:@""];
    heading.submenu=[[[NSMenu alloc]initWithTitle:@"Help"]autorelease];
    NSApp.helpMenu=nil;NSApp.mainMenu=main;
    CHECK(NSApp.helpMenu==nil); // A displayed English title is not role metadata.
    MenuFixtureOwner *owner=[MenuFixtureOwner new];owner.allowShift=YES;
    @autoreleasepool {
        NSNib *nib=[[[NSNib alloc]initWithNibData:menuModel(@"_NSHelpMenu",@"帮助",NO) bundle:nil]autorelease];
        NSArray *top=nil;CHECK([nib instantiateWithOwner:owner topLevelObjects:&top]);
        CHECK(top.count==1 && NSApp.helpMenu==top[0] && NSApp.mainMenu==main);
        CHECK(owner.awakeSawConnectedHelp && [NSApp.helpMenu.title isEqual:@"帮助"]);
        [NSApp.helpMenu performActionForItemAtIndex:0];CHECK(owner.plainCalls==1);
    }
    NSMenu *registered=NSApp.helpMenu;
    @autoreleasepool {
        NSNib *ordinary=[[[NSNib alloc]initWithNibData:menuModel(@"_NSContextMenu",@"Help",NO) bundle:nil]autorelease];
        NSArray *top=nil;CHECK([ordinary instantiateWithOwner:owner topLevelObjects:&top]);
        CHECK(top.count==1 && NSApp.helpMenu==registered && NSApp.mainMenu==main);
    }
    NSApp.helpMenu=nil;CHECK(NSApp.helpMenu==nil && NSApp.mainMenu==main);
    @autoreleasepool {
        NSNib *outlet=[[[NSNib alloc]initWithNibData:menuModel(@"_NSContextMenu",@"دليل",YES) bundle:nil]autorelease];
        NSArray *top=nil;CHECK([outlet instantiateWithOwner:owner topLevelObjects:&top]);
        CHECK(top.count==1 && NSApp.helpMenu==top[0] && NSApp.mainMenu==main);
        CHECK(owner.awakeSawConnectedHelp && [NSApp.helpMenu.title isEqual:@"دليل"]);
    }
    NSApp.mainMenu=nil;
    CHECK(NSApp.helpMenu && [NSApp.helpMenu.title isEqual:@"دليل"]);
    NSApp.helpMenu=nil;CHECK(NSApp.helpMenu==nil);
    NSApp.mainMenu=previousMain;NSApp.helpMenu=previousHelp;
    [previousMain release];[previousHelp release];[main release];[owner release];
    puts("help-menu:retain replace self-assignment nil dealloc independent-main localized-archive-role outlet-before-awake real-action");
}
static void key(NSEventType type,NSEventModifierFlags flags) {
    NSEvent *event=[NSEvent keyEventWithType:type location:NSZeroPoint modifierFlags:flags timestamp:0
        windowNumber:0 context:nil characters:(flags&NSEventModifierFlagShift)?@"O":@"o"
        charactersIgnoringModifiers:@"o" isARepeat:NO keyCode:31];
    [NSApp sendEvent:event];
}
int main(int argc,char **argv) {@autoreleasepool {
    CHECK(argc==1||argc==3);[NSApplication sharedApplication];helpMenuChecks();
    NSData *named=argc==3?[NSData dataWithContentsOfFile:[NSString stringWithUTF8String:argv[1]]]:model(@"_NSMainMenu");
    NSData *ordinaryData=argc==3?[NSData dataWithContentsOfFile:[NSString stringWithUTF8String:argv[2]]]:model(@"_NSContextMenu");
    NSMenu *old=[[NSMenu alloc]initWithTitle:@"Existing explicit menu"];
    NSApp.mainMenu=old;
    MenuFixtureOwner *owner=[MenuFixtureOwner new];owner.allowShift=YES;
    __weak NSMenu *installed;
    @autoreleasepool {
        NSNib *nib=[[[NSNib alloc]initWithNibData:named bundle:nil]autorelease];
        NSArray *top=nil;CHECK(nib&&[nib instantiateWithOwner:owner topLevelObjects:&top]);
        CHECK(top.count==1&&[top[0] isKindOfClass:NSMenu.class]);
        CHECK(NSApp.mainMenu==top[0]&&NSApp.mainMenu!=old);
        CHECK(owner.awakes==1&&owner.awakeSawConnectedMenu);
        installed=NSApp.mainMenu;
    }
    // The application owns the registered menu after decoder/top-level pools drain.
    CHECK(installed&&installed==NSApp.mainMenu);
    @autoreleasepool {
        NSNib *ordinary=[[[NSNib alloc]initWithNibData:ordinaryData bundle:nil]autorelease];
        NSArray *top=nil;CHECK(ordinary&&[ordinary instantiateWithOwner:owner topLevelObjects:&top]);
        CHECK(top.count==1&&top[0]!=installed&&NSApp.mainMenu==installed);
    }
    [NSApp.mainMenu update];CHECK(owner.validations==2);
    key(NSEventTypeKeyDown,NSEventModifierFlagCommand);
    key(NSEventTypeKeyDown,NSEventModifierFlagCommand|NSEventModifierFlagShift);
    key(NSEventTypeKeyDown,NSEventModifierFlagCommand|NSEventModifierFlagShift|NSEventModifierFlagOption);
    key(NSEventTypeKeyUp,NSEventModifierFlagCommand|NSEventModifierFlagShift);
    CHECK(owner.plainCalls==1&&owner.shiftedCalls==1);
    owner.allowShift=NO;[NSApp.mainMenu update];CHECK(owner.validations==4);
    key(NSEventTypeKeyDown,NSEventModifierFlagCommand|NSEventModifierFlagShift);
    CHECK(owner.shiftedCalls==1);
    NSApp.mainMenu=old;[old release];[owner release];
    puts("main-menu-nib:named registration before awake retained menu ordinary isolation key dispatch validation");
}return 0;}
