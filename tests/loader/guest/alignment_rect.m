/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
#include <math.h>
@interface OrientationView : NSView
@property BOOL testFlipped;
@end
@implementation OrientationView
- (BOOL)isFlipped { return _testFlipped; }
@end
@interface InsetView : OrientationView
@property NSEdgeInsets testInsets;
@end
@implementation InsetView
- (NSEdgeInsets)alignmentRectInsets { return _testInsets; }
@end
static BOOL nearRect(NSRect a,NSRect b) {
    return fabs(a.origin.x-b.origin.x)<1e-8 && fabs(a.origin.y-b.origin.y)<1e-8 &&
           fabs(a.size.width-b.size.width)<1e-8 && fabs(a.size.height-b.size.height)<1e-8;
}
int main(void) { @autoreleasepool {
    NSView *plain=[[[NSView alloc] initWithFrame:NSMakeRect(4,7,100,80)] autorelease];
    NSEdgeInsets zero=plain.alignmentRectInsets;
    CHECK(!zero.top && !zero.left && !zero.bottom && !zero.right);
    CHECK(NSEqualRects([plain alignmentRectForFrame:plain.frame],plain.frame) && NSEqualRects([plain frameForAlignmentRect:plain.frame],plain.frame));
    CHECK(plain.firstBaselineOffsetFromTop==0 && plain.lastBaselineOffsetFromBottom==0);
    InsetView *view=[[[InsetView alloc] initWithFrame:NSMakeRect(10,20,100,80)] autorelease];
    view.testInsets=NSEdgeInsetsMake(2,3,5,7);
    CHECK(NSEqualRects([view alignmentRectForFrame:view.frame],NSMakeRect(13,25,90,73)));
    OrientationView *parent=[[[OrientationView alloc] initWithFrame:NSMakeRect(0,0,500,400)] autorelease];[parent addSubview:view];
    for(NSUInteger flip=0;flip<2;flip++)for(NSUInteger own=0;own<2;own++) {
        parent.testFlipped=flip;view.testFlipped=own;
        NSRect frame=NSMakeRect(10,20,100,80),aligned=[view alignmentRectForFrame:frame];
        CHECK(NSEqualRects(aligned,NSMakeRect(13,flip?22:25,90,73)));
        CHECK(NSEqualRects([view frameForAlignmentRect:aligned],frame));
        // Insets describe the frame in its parent's coordinates, independently
        // of the content bounds, and may expand beyond ornamented frame edges.
        view.bounds=NSMakeRect(-4,2,200,160);
        for(NSUInteger i=0;i<3;i++) {
            view.testInsets=i==0?NSEdgeInsetsMake(2,3,5,7):i==1?NSEdgeInsetsMake(-1,-2,-3,-4):NSEdgeInsetsMake(.125,1.25,2.5,3.75);
            NSRect arbitrary=NSMakeRect(-13.75,6.125,173.5,84.75);
            CHECK(nearRect([view frameForAlignmentRect:[view alignmentRectForFrame:arbitrary]],arbitrary));
        }
        view.testInsets=NSEdgeInsetsMake(2,3,5,7);
    }
    [view removeFromSuperview];view.testFlipped=YES;
    CHECK(NSEqualRects([view alignmentRectForFrame:NSMakeRect(10,20,100,80)],NSMakeRect(13,25,90,73)));
    puts("alignment-rect:default insets inverse frame conversion parent orientation bounds independence negative fractional");
} return 0; }
