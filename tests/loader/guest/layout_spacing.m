/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
#include <math.h>
static id ref(NSUInteger i) { return @{@"CF$UID":@(i)}; }
static id add(NSMutableArray *a,id o) { id r=ref(a.count);[a addObject:o];return r; }
static id type(NSMutableArray *a,NSString *name) { return add(a,@{@"$classname":name,@"$classes":@[name,@"NSObject"]}); }
int main(void) { @autoreleasepool {
    NSMutableArray *objects=[NSMutableArray arrayWithObject:@"$null"];
    id viewType=type(objects,@"NSView"),arrayType=type(objects,@"NSArray"),constraintType=type(objects,@"NSLayoutConstraint"),rootType=type(objects,@"NSIBObjectData"),space=add(objects,@"NSSpace");
    NSMutableDictionary *parent=[@{@"$class":viewType,@"NSFrameSize":@"{200, 80}"} mutableCopy];id p=add(objects,parent);
    id a=add(objects,@{@"$class":viewType,@"NSFrame":@"{{0, 0}, {30, 10}}",@"NSDoNotTranslateAutoresizingMask":@YES});
    id b=add(objects,@{@"$class":viewType,@"NSFrame":@"{{60, 0}, {30, 10}}",@"NSDoNotTranslateAutoresizingMask":@YES});
    parent[@"NSSubviews"]=add(objects,@{@"$class":arrayType,@"NS.objects":@[a,b]});
    NSMutableArray *records=[NSMutableArray array];
    // The first two archived constraints are the real failure pattern: a
    // symbolic sibling gap and an explicit eight-point required duplicate.
    NSArray *items=@[@[b,@5,a,@6,space],@[b,@5,a,@6,@8],@[a,@5,p,@5,space],@[p,@6,b,@6,space],@[a,@3,p,@3,space]];
    for(NSArray *i in items) {
        NSMutableDictionary *r=[@{@"$class":constraintType,@"NSFirstItem":i[0],@"NSFirstAttributeV2":i[1],@"NSSecondItem":i[2],@"NSSecondAttributeV2":i[3]} mutableCopy];
        if([i[4] isKindOfClass:NSDictionary.class])r[@"NSSymbolicConstant"]=i[4];else r[@"NSConstantV2"]=i[4];
        [records addObject:add(objects,r)];[r release];
    }
    parent[@"NSViewConstraints"]=add(objects,@{@"$class":arrayType,@"NS.objects":records});
    id top=add(objects,@{@"$class":arrayType,@"NS.objects":@[p]});
    id graph=add(objects,@{@"$class":rootType,@"NSTopLevelObjects":top});
    NSData *data=[NSPropertyListSerialization dataWithPropertyList:@{@"$archiver":@"NSKeyedArchiver",@"$version":@100000,@"$objects":objects,@"$top":@{@"IB.objectdata":graph}} format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
    NSNib *nib=[[[NSNib alloc]initWithNibData:data bundle:nil]autorelease];NSArray *topObjects=nil;CHECK([nib instantiateWithOwner:nil topLevelObjects:&topObjects]);
    NSView *root=topObjects[0];[parent release];CHECK(root.subviews.count==2 && root.constraints.count==5);
    CHECK([root.constraints[0] constant]==8 && [root.constraints[1] constant]==8);
    CHECK([root.constraints[2] constant]==20 && [root.constraints[3] constant]==20 && [root.constraints[4] constant]==20);
    [root layoutSubtreeIfNeeded];NSView *left=root.subviews[0],*right=root.subviews[1];
    CHECK(fabs(NSMinX(left.frame)-20)<1e-7 && fabs(NSMaxX(right.frame)-180)<1e-7);
    CHECK(fabs(NSMinX(right.frame)-NSMaxX(left.frame)-8)<1e-7 && !root.needsLayout);
    // Explicit mutation replaces symbolic interpretation for future layouts.
    NSLayoutConstraint *gap=root.constraints[0];gap.constant=12;CHECK(gap.constant==12);
}puts("layout-spacing:archived symbolic sibling8 container20 required duplicate and explicit override");return 0;}
