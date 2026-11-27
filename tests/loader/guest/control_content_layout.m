/* SPDX-License-Identifier: MIT -- public content-driven Auto Layout regression. */
#import <AppKit/AppKit.h>
#include <stdio.h>
#include <stdlib.h>
#include <math.h>
#include <string.h>
#include <objc/runtime.h>
#define CHECK(x) do { if(!(x)){fprintf(stderr,"content-layout:%d:%s\n",__LINE__,#x);return 1;} } while(0)
static CGFloat textWidth(NSTextField *field) {
    return [field.attributedStringValue.string sizeWithAttributes:@{NSFontAttributeName:field.font}].width;
}
static void layout(NSView *root) { [root layoutSubtreeIfNeeded]; }
static unsigned valueDeaths;
@interface ContentValueLifetime : NSObject <NSCopying> @end
@implementation ContentValueLifetime
- (id)copyWithZone:(NSZone *)zone { return [self retain]; }
- (NSString *)description { return @"lifetime value"; }
- (void)dealloc { ++valueDeaths; [super dealloc]; }
@end
int main(void) { @autoreleasepool {
    NSControl *owner=[[NSControl alloc]initWithFrame:NSZeroRect];
    ContentValueLifetime *ownedValue=[ContentValueLifetime new];
    owner.objectValue=ownedValue;[ownedValue release];
    @autoreleasepool {
        id saved=owner.objectValue;
        owner.objectValue=nil;
        CHECK(!valueDeaths);
        owner.objectValue=saved;
        CHECK(owner.objectValue==saved);
    }
    CHECK(!valueDeaths);
    owner.objectValue=nil;CHECK(valueDeaths==1);[owner release];
    NSView *root=[[[NSView alloc]initWithFrame:NSMakeRect(0,0,600,80)]autorelease];
    NSTextField *left=[NSTextField labelWithString:@"x"],*right=[NSTextField labelWithString:@"tail"];
    left.translatesAutoresizingMaskIntoConstraints=right.translatesAutoresizingMaskIntoConstraints=NO;
    left.usesSingleLineMode=right.usesSingleLineMode=YES;
    [root addSubview:left];[root addSubview:right];
    [root addConstraints:@[
      [NSLayoutConstraint constraintWithItem:left attribute:NSLayoutAttributeLeading relatedBy:NSLayoutRelationEqual toItem:root attribute:NSLayoutAttributeLeading multiplier:1 constant:20],
      [NSLayoutConstraint constraintWithItem:right attribute:NSLayoutAttributeLeading relatedBy:NSLayoutRelationEqual toItem:left attribute:NSLayoutAttributeTrailing multiplier:1 constant:8],
      [NSLayoutConstraint constraintWithItem:left attribute:NSLayoutAttributeTop relatedBy:NSLayoutRelationEqual toItem:root attribute:NSLayoutAttributeTop multiplier:1 constant:10],
      [NSLayoutConstraint constraintWithItem:right attribute:NSLayoutAttributeTop relatedBy:NSLayoutRelationEqual toItem:left attribute:NSLayoutAttributeTop multiplier:1 constant:0]]];
    layout(root);CGFloat initial=left.frame.size.width,oldRight=right.frame.origin.x;
    left.stringValue=@"A label grows when its content changes";layout(root);
    CHECK(left.frame.size.width>initial+50 && right.frame.origin.x>oldRight+50);
    CHECK(NSWidth([left.cell drawingRectForBounds:left.bounds])+.01>=textWidth(left));
    CGFloat wide=left.frame.size.width;
    left.cell.objectValue=@7;layout(root);CHECK(left.frame.size.width<wide-50);
    CHECK([left.stringValue isEqual:@"7"]);
    NSAttributedString *large=[[[NSAttributedString alloc]initWithString:@"large attributed value"
       attributes:@{NSFontAttributeName:[NSFont systemFontOfSize:22]}]autorelease];
    left.attributedStringValue=large;layout(root);CHECK(left.frame.size.width>initial+50);
    left.integerValue=123456;layout(root);CHECK([left.stringValue isEqual:@"123456"]);
    CHECK(NSWidth([left.cell drawingRectForBounds:left.bounds])+.01>=textWidth(left));
    left.stringValue=@"";layout(root);CHECK(left.frame.size.width<initial+1);
    NSMutableString *mutable=[NSMutableString stringWithString:@"seed"];
    left.objectValue=mutable;layout(root);CGFloat seedWidth=left.frame.size.width;
    [mutable appendString:@" expands after a later explicit assignment"];
    CHECK([left.stringValue isEqual:@"seed"]);
    left.objectValue=mutable;layout(root);CHECK(left.frame.size.width>seedWidth+50);
    NSMutableAttributedString *rich=[[[NSMutableAttributedString alloc]initWithString:@"rich seed"]autorelease];
    left.objectValue=rich;layout(root);
    [rich appendAttributedString:[[[NSAttributedString alloc]initWithString:@" appended outside the control"]autorelease]];
    CHECK([left.attributedStringValue.string isEqual:@"rich seed"]);
    left.objectValue=rich;layout(root);CHECK([left.attributedStringValue.string isEqual:rich.string]);
    CHECK(strstr(property_getAttributes(class_getProperty(NSCell.class,"objectValue")),",C"));
    CHECK(strstr(property_getAttributes(class_getProperty(NSControl.class,"objectValue")),",C"));
    NSCell *detached=[[[NSCell alloc]initTextCell:@"old"]autorelease];detached.objectValue=@"new";
    CHECK([detached.stringValue isEqual:@"new"]);
    puts("content-layout:string cell-object attributed numeric shrink neighbour reflow copied values");return 0;
}}
