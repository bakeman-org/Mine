/* SPDX-License-Identifier: MIT -- window/content priorities measured on macOS 26.6.2. */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
#include <math.h>
@interface WindowIntrinsicHeightView : NSView @end
@implementation WindowIntrinsicHeightView
- (NSSize)intrinsicContentSize { return NSMakeSize(NSViewNoIntrinsicMetric,60); }
@end
static BOOL near(CGFloat a,CGFloat b) { return fabs(a-b)<.00001; }
static NSUInteger phases;
static NSWindow *window(CGFloat height,BOOL translates) {
    NSWindow *w=[[NSWindow alloc]initWithContentRect:NSMakeRect(61,73,180,height)
        styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskResizable
        backing:NSBackingStoreBuffered defer:YES];
    w.releasedWhenClosed=NO;
    w.contentView.translatesAutoresizingMaskIntoConstraints=translates;
    return w;
}
static void state(NSWindow *w,CGFloat windowHeight,CGFloat viewWidth,CGFloat viewHeight,
                  NSSize fitting,CGFloat initialTop) {
    [w.contentView layoutSubtreeIfNeeded];
    NSRect frame=w.frame,content=[w contentRectForFrameRect:frame],view=w.contentView.frame;
    CHECK(near(frame.origin.x,61)&&near(NSMaxY(frame),initialTop));
    CHECK(near(frame.size.width,180)&&near(frame.size.height,windowHeight+28));
    CHECK(near(content.size.width,180)&&near(content.size.height,windowHeight));
    CHECK(near(view.origin.x,0)&&near(view.origin.y,0));
    CHECK(near(view.size.width,viewWidth)&&near(view.size.height,viewHeight));
    NSSize actual=w.contentView.fittingSize;
    CHECK(near(actual.width,fitting.width)&&near(actual.height,fitting.height));
    ++phases;
}
static void explicitHeight(float priority,BOOL translates) {
    NSWindow *w=window(160,translates);
    NSLayoutConstraint *height=[w.contentView.heightAnchor constraintEqualToConstant:100];
    height.priority=priority;height.active=YES;
    for(unsigned i=0;i<2;i++) {
        CGFloat h=100+20*i;height.constant=h;
        CGFloat windowHeight=translates&&priority>500?h:160;
        CGFloat viewHeight=translates&&priority<500?160:h;
        state(w,windowHeight,180,viewHeight,NSMakeSize(0,h),261);
    }
    [w release];
}
static void intrinsicHeight(CGFloat initial,BOOL translates) {
    NSWindow *w=window(initial,translates);NSView *root=w.contentView;
    NSView *child=[[[WindowIntrinsicHeightView alloc]initWithFrame:NSMakeRect(10,10,160,60)]autorelease];
    child.translatesAutoresizingMaskIntoConstraints=NO;[root addSubview:child];
    [NSLayoutConstraint activateConstraints:@[
        [child.topAnchor constraintEqualToAnchor:root.topAnchor constant:10],
        [child.bottomAnchor constraintEqualToAnchor:root.bottomAnchor constant:-10],
        [child.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:10],
        [child.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-10]]];
    CGFloat h=translates?fmax(initial,80):initial;
    state(w,h,translates?180:20,translates?h:80,NSMakeSize(20,80),initial+101);
    [child setContentHuggingPriority:510 forOrientation:NSLayoutConstraintOrientationVertical];
    state(w,translates?80:initial,translates?180:20,80,NSMakeSize(20,80),initial+101);
    [w release];
}
static NSData *archive(BOOL priorities) {
    NSMutableDictionary *view=[NSMutableDictionary dictionaryWithDictionary:@{
        @"$class":@{@"CF$UID":@2},@"NSFrame":@"{{0,0},{180,160}}",
        @"NSDoNotTranslateAutoresizingMask":@YES}];
    if(priorities) {
        view[@"NSHuggingPriority"]=@"{501,502}";
        view[@"NSAntiCompressionPriority"]=@"{751,752}";
    }
    return [NSPropertyListSerialization dataWithPropertyList:@{
        @"$archiver":@"NSKeyedArchiver",@"$version":@100000,
        @"$objects":@[@"$null",view,@{@"$classname":@"NSView",@"$classes":@[@"NSView",@"NSObject"]}],
        @"$top":@{@"root":@{@"CF$UID":@1}}}
        format:NSPropertyListXMLFormat_v1_0 options:0 error:NULL];
}
static void archivedPriorities(void) {
    for(unsigned explicit=0;explicit<2;explicit++) {
        NSView *view=[NSKeyedUnarchiver unarchiveObjectWithData:archive(explicit)];
        CHECK([view isKindOfClass:NSView.class]&&!view.translatesAutoresizingMaskIntoConstraints);
        CHECK(near([view contentHuggingPriorityForOrientation:NSLayoutConstraintOrientationHorizontal],explicit?501:250));
        CHECK(near([view contentHuggingPriorityForOrientation:NSLayoutConstraintOrientationVertical],explicit?502:250));
        CHECK(near([view contentCompressionResistancePriorityForOrientation:NSLayoutConstraintOrientationHorizontal],explicit?751:750));
        CHECK(near([view contentCompressionResistancePriorityForOrientation:NSLayoutConstraintOrientationVertical],explicit?752:750));
    }
}
int main(int argc,char **argv) { @autoreleasepool {
    [NSApplication sharedApplication];
    if(argc==2) { archivedPriorities();puts("window-layout:archived axis priorities");return 0; }
    explicitHeight(490,YES);explicitHeight(510,YES);
    explicitHeight(490,NO);explicitHeight(510,NO);
    intrinsicHeight(160,YES);intrinsicHeight(50,YES);intrinsicHeight(160,NO);
    CHECK(phases==14);
    NSWindow *api=window(160,YES);[api updateConstraintsIfNeeded];[api layoutIfNeeded];[api release];
    archivedPriorities();
    puts("window-layout:14 native priority phases translated independent roots intrinsic sizes archived axis priorities");
}return 0; }
