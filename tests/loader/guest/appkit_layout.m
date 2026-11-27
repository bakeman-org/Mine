/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
#include <math.h>
#include <dlfcn.h>
#include <string.h>
extern id mine_layout_installed_owner(NSLayoutConstraint *constraint);
@interface SizedView : NSView
@end
@implementation SizedView
- (NSSize)intrinsicContentSize {
    return NSMakeSize(60, 17);
}
@end
@interface FlippedLayoutView : NSView @end
@implementation FlippedLayoutView
- (BOOL)isFlipped { return YES; }
@end
@interface RequiredIntrinsicView : NSView @end
@implementation RequiredIntrinsicView
- (NSSize)intrinsicContentSize { return NSMakeSize(60, 37); }
@end
static BOOL near(CGFloat a, CGFloat b) {
    return fabs(a - b) < .0001;
}
static BOOL sameRect(NSRect a,NSRect b) {
    return near(a.origin.x,b.origin.x) && near(a.origin.y,b.origin.y) &&
        near(a.size.width,b.size.width) && near(a.size.height,b.size.height);
}
@interface LayoutMutationView : NSView {
@public
    NSLayoutConstraint *target;
    NSInteger mode;
    BOOL armed;
    CGFloat intrinsicWidth;
    NSUInteger updates;
}
@end
@implementation LayoutMutationView
- (NSSize)intrinsicContentSize {
    return NSMakeSize(intrinsicWidth > 0 ? intrinsicWidth : -1, -1);
}
- (void)mutate {
    if (!armed) return;
    armed = NO;
    if (mode == 1 || mode == 4) target.constant = 90;
    if (mode == 2) { intrinsicWidth = 55; [self invalidateIntrinsicContentSize]; }
    if (mode == 3) self.needsUpdateConstraints = YES;
}
- (void)setFrame:(NSRect)frame {
    [super setFrame:frame];
    if (mode != 4) [self mutate];
}
- (void)layout { [super layout]; if (mode == 4) [self mutate]; }
- (void)updateConstraints {
    [super updateConstraints];
    ++updates;
    if (mode == 3) target.constant = 65;
}
@end
@interface ThrowingLayoutView : NSView { @public BOOL shouldThrow; NSUInteger calls; }
@end
@implementation ThrowingLayoutView
- (void)layout {
    ++calls;
    if (shouldThrow) {
        shouldThrow = NO;
        [[NSException exceptionWithName:NSInvalidArgumentException
                                reason:@"authored layout failure" userInfo:nil] raise];
    }
    [super layout];
}
@end
static void callbackInvalidations(void) {
    for (NSInteger mode = 1; mode <= 4; ++mode) { @autoreleasepool {
        NSView *root = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 100)];
        LayoutMutationView *trigger = [[LayoutMutationView alloc] initWithFrame:NSMakeRect(0, 0, 1, 1)];
        NSView *peer = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 2, 2)];
        trigger.translatesAutoresizingMaskIntoConstraints = peer.translatesAutoresizingMaskIntoConstraints = NO;
        [root addSubview:trigger]; [root addSubview:peer];
        trigger->target = [peer.widthAnchor constraintEqualToConstant:40];
        [NSLayoutConstraint activateConstraints:@[
            [trigger.leftAnchor constraintEqualToAnchor:root.leftAnchor],
            [trigger.topAnchor constraintEqualToAnchor:root.topAnchor],
            [trigger.heightAnchor constraintEqualToConstant:20],
            [peer.leftAnchor constraintEqualToAnchor:trigger.rightAnchor],
            [peer.topAnchor constraintEqualToAnchor:root.topAnchor],
            [peer.heightAnchor constraintEqualToConstant:20], trigger->target
        ]];
        if (mode == 2) trigger->intrinsicWidth = 25;
        else [[trigger.widthAnchor constraintEqualToConstant:30] setActive:YES];
        trigger->mode = mode; trigger->armed = YES;
        [root layoutSubtreeIfNeeded];
        CHECK(near(mode == 2 ? NSWidth(trigger.frame) : NSWidth(peer.frame),
                   mode == 2 ? 55 : mode == 3 ? 65 : 90));
        CHECK(!root.needsLayout && !trigger.needsUpdateConstraints);
        if (mode == 3) CHECK(trigger->updates > 0);
    }}
    ThrowingLayoutView *root = [[ThrowingLayoutView alloc] initWithFrame:NSMakeRect(0, 0, 50, 50)];
    root->shouldThrow = YES; root.needsLayout = YES;
    BOOL caught = NO;
    @try { [root layoutSubtreeIfNeeded]; }
    @catch (NSException *exception) { caught = [exception.name isEqual:NSInvalidArgumentException]; }
    CHECK(caught && root.needsLayout);
    [root layoutSubtreeIfNeeded];
    CHECK(root->calls == 2 && !root.needsLayout);
}
static void translatedAutoresizing(void) {
    NSUInteger comparisons=0;
    for(NSUInteger flipped=0;flipped<2;flipped++)for(NSUInteger disabled=0;disabled<2;disabled++)
        for(NSUInteger test=0;test<64;test++) { @autoreleasepool {
            NSUInteger mask=(test+18)&63; // First reproduce the width/height-fill video hierarchy.
            Class viewClass=flipped ? FlippedLayoutView.class : NSView.class;
            NSView *root=[[NSView alloc] initWithFrame:NSMakeRect(0,0,400,280)];
            NSView *parent=[[viewClass alloc] initWithFrame:NSMakeRect(30,40,180,130)];
            parent.translatesAutoresizingMaskIntoConstraints=NO;parent.autoresizesSubviews=!disabled;
            [root addSubview:parent];
            NSRect initial=mask==18 ? NSMakeRect(0,0,180,130) : NSMakeRect(10,14,120,76);
            NSView *child=[[viewClass alloc] initWithFrame:initial];child.autoresizingMask=mask;[parent addSubview:child];
            CHECK(child.translatesAutoresizingMaskIntoConstraints);
            // The oracle runs normal NSView autoresizing without any layout
            // constraints. The LP hierarchy must preserve the same child frame
            // when an explicit constraint, rather than setFrame:, resizes its parent.
            NSView *oracle=[[viewClass alloc] initWithFrame:NSMakeRect(0,0,180,130)];oracle.autoresizesSubviews=!disabled;
            NSView *expected=[[viewClass alloc] initWithFrame:initial];expected.autoresizingMask=mask;[oracle addSubview:expected];
            NSView *grandchild=[[viewClass alloc] initWithFrame:NSZeroRect];grandchild.translatesAutoresizingMaskIntoConstraints=NO;[child addSubview:grandchild];
            NSLayoutConstraint *width=[parent.widthAnchor constraintEqualToConstant:180],*height=[parent.heightAnchor constraintEqualToConstant:130];
            [NSLayoutConstraint activateConstraints:@[
                [parent.leftAnchor constraintEqualToAnchor:root.leftAnchor constant:30],
                [parent.topAnchor constraintEqualToAnchor:root.topAnchor constant:110],width,height,
                [grandchild.leftAnchor constraintEqualToAnchor:child.leftAnchor constant:3],
                [grandchild.rightAnchor constraintEqualToAnchor:child.rightAnchor constant:-5],
                [grandchild.topAnchor constraintEqualToAnchor:child.topAnchor constant:4],
                [grandchild.heightAnchor constraintEqualToConstant:12]
            ]];
            const NSSize sizes[]={{100,80},{260,190},{180,130}};
            for(NSUInteger step=0;step<3;step++) {
                [oracle setFrameSize:sizes[step]];width.constant=sizes[step].width;height.constant=sizes[step].height;
                [root layoutSubtreeIfNeeded];
                if(!sameRect(child.frame,expected.frame))fprintf(stderr,
                    "translated-autoresizing flip=%lu disabled=%lu mask=%lu step=%lu got={%g,%g,%g,%g} expected={%g,%g,%g,%g}\n",
                    (unsigned long)flipped,(unsigned long)disabled,(unsigned long)mask,(unsigned long)step,
                    child.frame.origin.x,child.frame.origin.y,child.frame.size.width,child.frame.size.height,
                    expected.frame.origin.x,expected.frame.origin.y,expected.frame.size.width,expected.frame.size.height);
                CHECK(sameRect(child.frame,expected.frame));
                CHECK(near(NSMinX(grandchild.frame),3) && near(NSWidth(grandchild.frame),NSWidth(child.bounds)-8));
                CHECK(near(NSMinY(grandchild.frame),flipped ? 4 : NSHeight(child.bounds)-16) && near(NSHeight(grandchild.frame),12));
                comparisons++;
            }
        }}
    CHECK(comparisons==768);
}
static void generatedConstraintConflicts(void) {
    NSView *root = [[FlippedLayoutView alloc] initWithFrame:NSMakeRect(0,0,160,60)];
    NSMutableArray *children = [NSMutableArray array];
    for (NSUInteger i=0;i<2;++i) {
        NSView *child = [[RequiredIntrinsicView alloc] initWithFrame:NSMakeRect(5+70*i,7,60,16)];
        [child setContentCompressionResistancePriority:1000 forOrientation:NSLayoutConstraintOrientationVertical];
        [root addSubview:child]; [children addObject:child];
        [NSLayoutConstraint activateConstraints:@[
            [root.rightAnchor constraintGreaterThanOrEqualToAnchor:child.rightAnchor constant:5],
            [root.bottomAnchor constraintGreaterThanOrEqualToAnchor:child.bottomAnchor constant:5]
        ]];
    }
    // The generated frame fixes each height at 16, while required compression
    // requests at least 37. Recover whole equations without resizing the frame
    // merely to measure it or throwing before considering explicit constraints.
    NSRect before=root.frame;
    NSSize fit=root.fittingSize;
    CHECK(near(fit.width,140) && near(fit.height,28) && sameRect(root.frame,before));
    [root layoutSubtreeIfNeeded];
    for (NSView *child in children) {
        CHECK(near(NSHeight(child.frame),16) && near(NSWidth(child.frame),60));
        CHECK(near([child contentCompressionResistancePriorityForOrientation:NSLayoutConstraintOrientationVertical],1000));
    }
}
int main(void) {
    @autoreleasepool {
        Dl_info provider={0};CHECK(dladdr((__bridge const void *)NSLayoutConstraint.class,&provider));
        Dl_info owner={0};CHECK(dladdr((const void *)&mine_layout_installed_owner,&owner));
        CHECK(provider.dli_fbase==owner.dli_fbase);
        // Same-image ownership is asserted above; printing the absolute path
        // would make the expected output installation-dependent.
        void *appkit=dlopen("/System/Library/Frameworks/AppKit.framework/AppKit",RTLD_NOW|RTLD_NOLOAD);
        CHECK(appkit && dlsym(appkit,"OBJC_CLASS_$_NSLayoutConstraint")==(__bridge void *)NSLayoutConstraint.class);
        NSString *bindingA=@"a",*bindingB=@"b";
        NSDictionary *bindings=NSDictionaryOfVariableBindings(bindingA, bindingB);
        CHECK(bindings.count==2&&bindings[@"bindingA"]==bindingA&&bindings[@"bindingB"]==bindingB);
        NSView *root = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 320, 120)],
               *left = [NSView new], *right = [NSView new];
        left.translatesAutoresizingMaskIntoConstraints =
            right.translatesAutoresizingMaskIntoConstraints = NO;
        [root addSubview:left];
        [root addSubview:right];
        NSDictionary *views = @{@"a" : left, @"b" : right};
        NSArray *h = [NSLayoutConstraint constraintsWithVisualFormat:@"H:|-pad-[a][b(>=30)]-pad-|"
                                                             options:NSLayoutFormatAlignAllCenterY
                                                             metrics:@{
                                                                 @"pad" : @10
                                                             }
                                                               views:views];
        [NSLayoutConstraint activateConstraints:h];
        NSLayoutConstraint *width = [left.widthAnchor constraintEqualToConstant:80],
                           *top = [left.topAnchor constraintEqualToAnchor:root.topAnchor
                                                                 constant:7];
        [NSLayoutConstraint activateConstraints:@[
            width, top, [left.heightAnchor constraintEqualToConstant:20],
            [right.heightAnchor constraintEqualToAnchor:left.heightAnchor]
        ]];
        [root layoutSubtreeIfNeeded];
        CHECK(near(NSMinX(left.frame), 10) && near(NSWidth(left.frame), 80) &&
              near(NSMinY(left.frame), 93));
        CHECK(near(NSMinX(right.frame), 90) && near(NSWidth(right.frame), 220) &&
              near(NSMidY(right.frame), NSMidY(left.frame)));
        width.active = NO;
        NSLayoutConstraint *strong = [left.widthAnchor constraintEqualToConstant:85],
                           *weak = [left.widthAnchor constraintEqualToConstant:50];
        strong.priority = 750;
        weak.priority = 250;
        [NSLayoutConstraint activateConstraints:@[ weak, strong ]];
        [root setFrameSize:NSMakeSize(400, 120)];
        [root layoutSubtreeIfNeeded];
        CHECK(near(NSWidth(left.frame), 85) && near(NSWidth(right.frame), 295));
        strong.constant = 70;
        [root layoutSubtreeIfNeeded];
        CHECK(near(NSWidth(left.frame), 70));
        [right removeFromSuperview];
        for (NSLayoutConstraint *c in root.constraints)
            CHECK(c.firstItem != right && c.secondItem != right);
        BOOL caught = NO;
        @try {
            [NSLayoutConstraint
                activateConstraints:@[ [right.topAnchor constraintEqualToAnchor:left.topAnchor] ]];
        } @catch (NSException *e) {
            caught = [e.name isEqual:NSInvalidArgumentException];
        }
        CHECK(caught);
        NSView *box = [NSView new];
        SizedView *s = [SizedView new];
        s.translatesAutoresizingMaskIntoConstraints = NO;
        [box addSubview:s];
        for (NSString *fmt in @[ @"H:|-4-[x]-6-|", @"V:|-5-[x]-3-|" ]) {
            [NSLayoutConstraint
                activateConstraints:[NSLayoutConstraint constraintsWithVisualFormat:fmt
                                                                            options:0
                                                                            metrics:nil
                                                                              views:@{@"x" : s}]];
        }
        NSSize fit = box.fittingSize;
        CHECK(near(fit.width, 70) && near(fit.height, 25));
        generatedConstraintConflicts();
        translatedAutoresizing();
        callbackInvalidations();
    }
    puts("appkit-layout:anchors inequalities priorities resize fitting visual-format ownership; generated required-constraint conflict recovery; 768 translated spring/strut oracle comparisons; callback invalidations and exception retry");
    return 0;
}
