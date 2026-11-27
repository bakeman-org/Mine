/* SPDX-License-Identifier: MIT -- pending intrinsic layout survives attachment. */
#import <AppKit/AppKit.h>
#include <stdio.h>
#include <stdlib.h>
#define CHECK(x) do { if(!(x)){fprintf(stderr,"reparent-layout:%d:%s\n",__LINE__,#x);return 1;} } while(0)
static unsigned sortedViewDeaths;
@interface OrderedView : NSView { @public NSInteger rank;unsigned willMoves,didMoves; } @end
@implementation OrderedView
- (void)viewWillMoveToSuperview:(NSView *)parent { ++willMoves;[super viewWillMoveToSuperview:parent]; }
- (void)viewDidMoveToSuperview { ++didMoves;[super viewDidMoveToSuperview]; }
- (void)dealloc { ++sortedViewDeaths;[super dealloc]; }
@end
struct SortContext { NSInteger direction;unsigned calls; };
static NSComparisonResult compareViews(NSView *lhs,NSView *rhs,void *context) {
    struct SortContext *order=context;++order->calls;
    NSInteger a=((OrderedView *)lhs)->rank,b=((OrderedView *)rhs)->rank;
    return (a<b?NSOrderedAscending:a>b?NSOrderedDescending:NSOrderedSame)*order->direction;
}
@interface AutoSortingView : NSView { @public unsigned additions; } @end
@implementation AutoSortingView
- (void)addSubview:(NSView *)view positioned:(NSWindowOrderingMode)place relativeTo:(NSView *)other {
    ++additions;[super addSubview:view positioned:place relativeTo:other];
    struct SortContext order={1,0};[self sortSubviewsUsingFunction:compareViews context:&order];
}
@end
@interface BackingWindow : NSWindow @end
@implementation BackingWindow
- (CGFloat)backingScaleFactor { return 2; }
@end
@interface ReparentedView : NSView {
@public
    NSWindow *expectedWindow;
    NSView *oldParent, *newParent;
    unsigned callbacks;
    BOOL compatible;
}
@end
@implementation ReparentedView
- (void)recordCallback:(unsigned)expected parent:(NSView *)parent {
    if (!expectedWindow) return;
    NSSize pixels = [self convertSizeToBacking:NSMakeSize(1,1)];
    compatible = compatible && callbacks == expected && self.superview == parent &&
        self.window == expectedWindow && NSEqualSizes(pixels, NSMakeSize(2,2));
    ++callbacks;
}
- (void)viewWillMoveToSuperview:(NSView *)parent {
    if (expectedWindow) compatible = compatible && parent == newParent;
    [self recordCallback:0 parent:oldParent];
    [super viewWillMoveToSuperview:parent];
}
- (void)viewDidMoveToSuperview {
    [self recordCallback:1 parent:newParent];
    [super viewDidMoveToSuperview];
}
- (void)viewWillMoveToWindow:(NSWindow *)window {
    if (expectedWindow) compatible = compatible && window == expectedWindow;
    [self recordCallback:2 parent:newParent];
    [super viewWillMoveToWindow:window];
}
- (void)viewDidMoveToWindow {
    [self recordCallback:3 parent:newParent];
    [super viewDidMoveToWindow];
}
@end
int main(void) { @autoreleasepool {
    @autoreleasepool {
        AutoSortingView *automatic=[[[AutoSortingView alloc]initWithFrame:NSMakeRect(0,0,80,80)]autorelease];
        OrderedView *high=[[[OrderedView alloc]initWithFrame:NSMakeRect(0,0,40,40)]autorelease];
        OrderedView *low=[[[OrderedView alloc]initWithFrame:NSMakeRect(0,0,40,40)]autorelease];
        high->rank=2;low->rank=1;[automatic addSubview:high];[automatic addSubview:low];
        CHECK(automatic->additions==2 && automatic.subviews[0]==low && automatic.subviews[1]==high);
        CHECK(high->willMoves==1 && high->didMoves==1 && low->willMoves==1 && low->didMoves==1);
    }
    sortedViewDeaths=0;
    NSAutoreleasePool *sortPool=[NSAutoreleasePool new];
    NSView *sortingParent=[[NSView alloc]initWithFrame:NSMakeRect(0,0,80,80)];
    OrderedView *a=[[OrderedView alloc]initWithFrame:NSMakeRect(0,0,40,40)],*b=[[OrderedView alloc]initWithFrame:NSMakeRect(0,0,40,40)],*c=[[OrderedView alloc]initWithFrame:NSMakeRect(0,0,40,40)];
    a->rank=2;b->rank=1;c->rank=3;[sortingParent addSubview:a];[sortingParent addSubview:b];[sortingParent addSubview:c];[a release];[b release];[c release];
    NSLayoutConstraint *kept=[a.widthAnchor constraintEqualToConstant:40];[sortingParent addConstraint:kept];
    struct SortContext order={1,0};[sortingParent sortSubviewsUsingFunction:compareViews context:&order];
    CHECK(order.calls && sortingParent.subviews[0]==b && sortingParent.subviews[1]==a && sortingParent.subviews[2]==c);
    CHECK([sortingParent hitTest:NSMakePoint(10,10)]==c);
    order.direction=-1;[sortingParent sortSubviewsUsingFunction:compareViews context:&order];
    CHECK(sortingParent.subviews[0]==c && sortingParent.subviews[1]==a && sortingParent.subviews[2]==b && [sortingParent hitTest:NSMakePoint(10,10)]==b);
    CHECK(a.superview==sortingParent && b.superview==sortingParent && c.superview==sortingParent && a.nextResponder==sortingParent);
    CHECK(a->willMoves==1 && a->didMoves==1 && b->willMoves==1 && b->didMoves==1 && c->willMoves==1 && c->didMoves==1);
    CHECK([sortingParent.constraints containsObject:kept] && !sortedViewDeaths);
    [sortPool drain];[sortingParent release];CHECK(sortedViewDeaths==3);

    BackingWindow *window = [[[BackingWindow alloc] initWithContentRect:NSMakeRect(0,0,200,100)
        styleMask:0 backing:NSBackingStoreBuffered defer:YES] autorelease];
    window.releasedWhenClosed = NO;
    ReparentedView *moved = [[[ReparentedView alloc] initWithFrame:NSMakeRect(2,3,20,18)] autorelease];
    moved->oldParent = [[[NSView alloc] initWithFrame:NSMakeRect(0,0,100,100)] autorelease];
    moved->newParent = [[[NSView alloc] initWithFrame:NSMakeRect(100,0,100,100)] autorelease];
    [window.contentView addSubview:moved->oldParent];
    [window.contentView addSubview:moved->newParent];
    [moved->oldParent addSubview:moved];
    moved->expectedWindow = window;
    moved->compatible = YES;
    [moved->newParent addSubview:moved];
    CHECK(moved->compatible && moved->callbacks==4 && !moved->oldParent.subviews.count);
    CHECK(moved->newParent.subviews.firstObject==moved && moved.nextResponder==moved->newParent);
    moved->expectedWindow = nil;
    [moved removeFromSuperview];
    CHECK(!moved.window && !moved.superview && NSEqualSizes([moved convertSizeToBacking:NSMakeSize(1,1)], NSMakeSize(1,1)));
    [window close];

    NSView *inner=[[[NSView alloc]initWithFrame:NSMakeRect(0,0,500,80)]autorelease];
    NSTextField *label=[NSTextField labelWithString:@"x"];
    label.translatesAutoresizingMaskIntoConstraints=NO;[inner addSubview:label];
    [inner addConstraints:@[
       [NSLayoutConstraint constraintWithItem:label attribute:NSLayoutAttributeLeading relatedBy:NSLayoutRelationEqual toItem:inner attribute:NSLayoutAttributeLeading multiplier:1 constant:10],
       [NSLayoutConstraint constraintWithItem:label attribute:NSLayoutAttributeTop relatedBy:NSLayoutRelationEqual toItem:inner attribute:NSLayoutAttributeTop multiplier:1 constant:10]]];
    [inner layoutSubtreeIfNeeded];CGFloat initial=label.frame.size.width;
    label.stringValue=@"Pending layout must survive attachment to a clean parent";
    // Isolate the hierarchy bug even on the baseline with missing cell invalidation.
    [label invalidateIntrinsicContentSize];
    NSView *outer=[[[NSView alloc]initWithFrame:NSMakeRect(0,0,500,80)]autorelease];
    [outer layoutSubtreeIfNeeded];[outer addSubview:inner];[outer layoutSubtreeIfNeeded];
    CHECK(label.frame.size.width>initial+100);
    NSRect frame=label.frame;[outer layoutSubtreeIfNeeded];CHECK(NSEqualRects(label.frame,frame));
    puts("reparent-layout:pending intrinsic content preserved at clean parent attachment");return 0;
}}
