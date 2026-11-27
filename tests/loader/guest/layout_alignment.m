/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
#include <math.h>
@interface AlignmentRoot:NSView @end
@implementation AlignmentRoot
- (BOOL)isFlipped { return YES; }
@end
@interface AlignmentMetricView:NSView @end
@implementation AlignmentMetricView
- (NSEdgeInsets)alignmentRectInsets { return NSEdgeInsetsMake(2,3,4,5); }
- (NSSize)intrinsicContentSize { return NSMakeSize(30,20); }
- (CGFloat)firstBaselineOffsetFromTop { return 11; }
- (CGFloat)lastBaselineOffsetFromBottom { return 9; }
@end
@interface AlignmentBaselineView:NSView @end
@implementation AlignmentBaselineView
- (NSSize)intrinsicContentSize { return NSMakeSize(20,10); }
- (CGFloat)firstBaselineOffsetFromTop { return 8; }
- (CGFloat)lastBaselineOffsetFromBottom { return 2; }
@end
static BOOL near(CGFloat a,CGFloat b) { return fabs(a-b)<1e-7; }
static void link(NSView*p,NSView*a,NSInteger aa,NSView*b,NSInteger ba,CGFloat c) {
 [p addConstraint:[NSLayoutConstraint constraintWithItem:a attribute:aa relatedBy:0 toItem:b attribute:ba multiplier:1 constant:c]];
}
int main(void){@autoreleasepool{
 AlignmentRoot *root=[[[AlignmentRoot alloc]initWithFrame:NSMakeRect(0,0,200,100)]autorelease];
 AlignmentMetricView *a=[[[AlignmentMetricView alloc]initWithFrame:NSMakeRect(5,6,30,20)]autorelease];a.translatesAutoresizingMaskIntoConstraints=NO;[root addSubview:a];
 link(root,a,NSLayoutAttributeLeading,root,NSLayoutAttributeLeading,20);link(root,a,NSLayoutAttributeTop,root,NSLayoutAttributeTop,20);
 AlignmentBaselineView *b=[[[AlignmentBaselineView alloc]initWithFrame:NSMakeRect(0,0,20,10)]autorelease];b.translatesAutoresizingMaskIntoConstraints=NO;[root addSubview:b];
 link(root,b,NSLayoutAttributeLeading,a,NSLayoutAttributeTrailing,8);link(root,b,NSLayoutAttributeLastBaseline,a,NSLayoutAttributeLastBaseline,0);
 AlignmentMetricView *c=[[[AlignmentMetricView alloc]initWithFrame:NSMakeRect(0,0,30,20)]autorelease];c.translatesAutoresizingMaskIntoConstraints=NO;[root addSubview:c];
 link(root,c,NSLayoutAttributeCenterX,root,NSLayoutAttributeCenterX,0);link(root,c,NSLayoutAttributeCenterY,root,NSLayoutAttributeCenterY,0);
 [root layoutSubtreeIfNeeded];
 CHECK(near(a.frame.origin.x,17) && near(a.frame.origin.y,18) && near(a.frame.size.width,38) && near(a.frame.size.height,26));
 CHECK(near(b.frame.origin.x,58) && near(b.frame.origin.y,23) && near(b.frame.size.height,10));
 CHECK(near(c.frame.origin.x,82) && near(c.frame.origin.y,38) && near(c.frame.size.width,38) && near(c.frame.size.height,26));
 // Explicit dimensions are alignment sizes. A non-default content bounds
 // scale must not multiply the fixed decoration insets a second time.
 a.bounds=NSMakeRect(0,0,76,52);link(root,a,NSLayoutAttributeWidth,nil,0,30);link(root,a,NSLayoutAttributeHeight,nil,0,20);
 link(root,b,NSLayoutAttributeFirstBaseline,a,NSLayoutAttributeFirstBaseline,0);[root layoutSubtreeIfNeeded];
 CHECK(near(a.frame.origin.x,17) && near(a.frame.origin.y,18) && near(a.frame.size.width,38) && near(a.frame.size.height,26));
 CHECK(near(b.frame.origin.y,23) && !root.needsLayout);
 NSStackView *stack=[[[NSStackView alloc]initWithFrame:NSMakeRect(0,0,200,100)]autorelease];
 stack.edgeInsets=NSEdgeInsetsMake(0,10,0,10);stack.spacing=8;
 AlignmentMetricView *s1=[[[AlignmentMetricView alloc]initWithFrame:NSMakeRect(0,0,30,20)]autorelease];
 AlignmentMetricView *s2=[[[AlignmentMetricView alloc]initWithFrame:NSMakeRect(0,0,30,20)]autorelease];
 [stack addArrangedSubview:s1];[stack addArrangedSubview:s2];[stack layoutSubtreeIfNeeded];
 CHECK(near(s1.frame.origin.x,7) && near(s2.frame.origin.x,45));
 CHECK(near(s1.frame.size.width,38) && near(s2.frame.size.width,38));
 AlignmentMetricView *scaled=[[[AlignmentMetricView alloc]initWithFrame:NSMakeRect(0,0,50,30)]autorelease];
 scaled.bounds=NSMakeRect(0,0,100,60);scaled.translatesAutoresizingMaskIntoConstraints=NO;[root addSubview:scaled];
 link(root,scaled,NSLayoutAttributeLeading,root,NSLayoutAttributeLeading,20);link(root,scaled,NSLayoutAttributeTop,root,NSLayoutAttributeTop,20);
 [root layoutSubtreeIfNeeded];
 CHECK(near(scaled.frame.origin.x,17) && near(scaled.frame.origin.y,18) && near(scaled.frame.size.width,38) && near(scaled.frame.size.height,26));
 CHECK(near(scaled.bounds.size.width,76) && near(scaled.bounds.size.height,52));
}puts("layout-alignment:frame insets intrinsic dimensions centers first last baselines bounds scaling");return 0;}
