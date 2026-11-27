/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
@interface TabFocus : NSView @end
@implementation TabFocus
- (BOOL)acceptsFirstResponder { return YES; }
@end
static id ref(NSUInteger n){return @{@"CF$UID":@(n)};}
static id add(NSMutableArray *o,id v){id r=ref(o.count);[o addObject:v];return r;}
static id cls(NSMutableArray *o,NSString *n){return add(o,@{@"$classname":n,@"$classes":@[n,@"NSObject"]});}
static NSData *archive(void){
    NSMutableArray *o=[NSMutableArray arrayWithObject:@"$null"];
    id tabClass=cls(o,@"NSTabView"),itemClass=cls(o,@"NSTabViewItem"),viewClass=cls(o,@"NSView"),focusClass=cls(o,@"TabFocus"),arrayClass=cls(o,@"NSArray"),fontClass=cls(o,@"NSFont");
    id tab=add(o,[NSMutableDictionary dictionary]),a=add(o,[NSMutableDictionary dictionary]),b=add(o,[NSMutableDictionary dictionary]);
    id focusA=add(o,@{@"$class":focusClass,@"NSFrame":add(o,@"{{1, 2}, {8, 8}}")});
    id focusB=add(o,@{@"$class":focusClass,@"NSFrame":add(o,@"{{3, 4}, {8, 8}}")});
    id va=add(o,@{@"$class":viewClass,@"NSFrame":add(o,@"{{0, 0}, {40, 20}}"),@"NSSubviews":add(o,@{@"$class":arrayClass,@"NS.objects":@[focusA]})});
    id vb=add(o,@{@"$class":viewClass,@"NSFrame":add(o,@"{{0, 0}, {40, 20}}"),@"NSSubviews":add(o,@{@"$class":arrayClass,@"NS.objects":@[focusB]})});
    [o[[tab[@"CF$UID"] unsignedIntegerValue]] addEntriesFromDictionary:@{@"$class":tabClass,@"NSFrame":add(o,@"{{2, 3}, {100, 60}}"),@"NSTvFlags":@6,
       @"NSFont":add(o,@{@"$class":fontClass,@"NSName":add(o,@"MineSans"),@"NSSize":@11}),
       @"NSTabViewItems":add(o,@{@"$class":arrayClass,@"NS.objects":@[a,b]}),@"NSSelectedTabViewItem":b,
       @"NSSubviews":add(o,@{@"$class":arrayClass,@"NS.objects":@[vb]})}];
    [o[[a[@"CF$UID"] unsignedIntegerValue]] addEntriesFromDictionary:@{@"$class":itemClass,@"NSIdentifier":add(o,@"a"),@"NSLabel":add(o,@"Alpha"),@"NSView":va,@"NSTabView":tab,@"NSInitialFirstResponder":focusA}];
    [o[[b[@"CF$UID"] unsignedIntegerValue]] addEntriesFromDictionary:@{@"$class":itemClass,@"NSIdentifier":add(o,@"b"),@"NSLabel":add(o,@"Beta"),@"NSView":vb,@"NSTabView":tab,@"NSInitialFirstResponder":focusB}];
    NSDictionary *root=@{@"$archiver":@"NSKeyedArchiver",@"$version":@100000,@"$objects":o,@"$top":@{@"tabs":tab,@"item":a}};
    return [NSPropertyListSerialization dataWithPropertyList:root format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
}
int main(void){@autoreleasepool{
    NSData *data=archive();CHECK(data);
    for(NSUInteger itemFirst=0;itemFirst<2;itemFirst++){
        NSKeyedUnarchiver *u=[[[NSKeyedUnarchiver alloc] initForReadingWithData:data] autorelease];
        NSTabViewItem *first=itemFirst?[u decodeObjectForKey:@"item"]:nil;
        NSTabView *tabs=[u decodeObjectForKey:@"tabs"];
        CHECK(tabs.numberOfTabViewItems==2 && tabs.tabViewType==NSNoTabsNoBorder && tabs.font.pointSize==11);
        NSTabViewItem *a=[tabs tabViewItemAtIndex:0],*b=[tabs tabViewItemAtIndex:1];
        CHECK(!itemFirst || first==a);
        CHECK(a.tabView==tabs && b.tabView==tabs && [a.identifier isEqual:@"a"] && [b.label isEqual:@"Beta"]);
        CHECK(tabs.selectedTabViewItem==b && b.view.superview==tabs && !a.view.superview && tabs.subviews.count==1);
        CHECK([a.initialFirstResponder isKindOfClass:TabFocus.class] && a.initialFirstResponder.superview==a.view);
        CHECK(b.initialFirstResponder.superview==b.view && NSEqualRects(b.view.frame,tabs.contentRect));
        [tabs selectTabViewItemWithIdentifier:@"a"];
        CHECK(tabs.selectedTabViewItem==a && a.view.superview==tabs && !b.view.superview && tabs.subviews.count==1);
        [tabs setFrameSize:NSMakeSize(140,90)];[tabs layoutSubtreeIfNeeded];CHECK(NSEqualRects(a.view.frame,tabs.contentRect));
        [u finishDecoding];
    }
}puts("tab-nib:cyclic owners item-first selected content font type focus layout");return 0;}
