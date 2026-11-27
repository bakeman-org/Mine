/* SPDX-License-Identifier: MIT */
#import "../Foundation/FoundationPrivate.h"
#import <AppKit/AppKit.h>
#import <objc/runtime.h>
static char visibilityKey;
@implementation NSStackView {
    NSMutableArray *_areas[3];
    BOOL _organizing;
}
- (instancetype)initWithFrame:(NSRect)f {
    if ((self = [super initWithFrame:f])) {
        for (int i = 0; i < 3; i++)
            _areas[i] = [NSMutableArray new];
        _alignment = NSLayoutAttributeCenterY;
        _spacing = 8;
        _detachesHiddenViews = YES;
        _distribution = NSStackViewDistributionGravityAreas;
    }
    return self;
}
+ (instancetype)stackViewWithViews:(NSArray *)views {
    NSStackView *s = [[[self alloc] initWithFrame:NSZeroRect] autorelease];
    for (NSView *v in views)
        [s addArrangedSubview:v];
    return s;
}
- (NSArray *)arrangedSubviews {
    NSMutableArray *out = [NSMutableArray array];
    for (int i = 0; i < 3; i++)
        [out addObjectsFromArray:_areas[i]];
    return [[out copy] autorelease];
}
- (NSArray *)detachedViews {
    NSMutableArray *out = [NSMutableArray array];
    for (NSView *v in self.arrangedSubviews)
        if (v.superview != self)
            [out addObject:v];
    return [[out copy] autorelease];
}
- (NSMutableArray *)mineArea:(NSInteger)g {
    if (g < 1 || g > 3)
        mineRaise(NSInvalidArgumentException, @"Invalid stack gravity");
    return _areas[g - 1];
}
- (NSArray *)viewsInGravity:(NSInteger)g {
    return [[[self mineArea:g] copy] autorelease];
}
- (void)mineInvalidate {
    [self invalidateIntrinsicContentSize];
    self.needsLayout = YES;
}
- (void)mineAttach:(NSView *)v {
    BOOL detaching = _detachesHiddenViews && v.hidden;
    _organizing = YES;
    @try {
        if (detaching && v.superview == self)
            [v removeFromSuperview];
        else if (!detaching && v.superview != self)
            [self addSubview:v];
    } @finally {
        _organizing = NO;
    }
    [self mineInvalidate];
}
- (void)mineAdd:(NSView *)v in:(NSMutableArray *)group at:(NSUInteger)i {
    if (!v || [self isDescendantOf:v])
        mineRaise(NSInvalidArgumentException, @"Invalid arranged view");
    NSStackView *previous = objc_getAssociatedObject(v, &visibilityKey);
    if (previous && previous != self)
        [previous removeArrangedSubview:v];
    BOOL existing = NO;
    for (int k = 0; k < 3; k++) {
        NSUInteger old = [_areas[k] indexOfObjectIdenticalTo:v];
        if (old != NSNotFound) {
            if (_areas[k] == group && old < i)
                i--;
            [_areas[k] removeObjectAtIndex:old];
            existing = YES;
            break;
        }
    }
    [group insertObject:v atIndex:i];
    if (!existing) {
        objc_setAssociatedObject(v, &visibilityKey, self, OBJC_ASSOCIATION_ASSIGN);
        [v addObserver:self forKeyPath:@"hidden" options:0 context:&visibilityKey];
    }
    v.translatesAutoresizingMaskIntoConstraints = NO;
    [self mineAttach:v];
}
- (void)addView:(NSView *)v inGravity:(NSInteger)g {
    NSMutableArray *group = [self mineArea:g];
    [self mineAdd:v in:group at:group.count];
}
- (void)addArrangedSubview:(NSView *)v {
    [self addView:v inGravity:NSStackViewGravityLeading];
}
- (void)insertArrangedSubview:(NSView *)v atIndex:(NSUInteger)i {
    if (i > self.arrangedSubviews.count)
        mineRaise(NSRangeException, @"Invalid arranged view index");
    for (int k = 0; k < 3; k++) {
        if (i <= _areas[k].count) {
            [self mineAdd:v in:_areas[k] at:i];
            break;
        }
        i -= _areas[k].count;
    }
}
- (void)removeArrangedSubview:(NSView *)v {
    for (int k = 0; k < 3; k++) {
        NSUInteger i = [_areas[k] indexOfObjectIdenticalTo:v];
        if (i != NSNotFound) {
            [v removeObserver:self forKeyPath:@"hidden" context:&visibilityKey];
            objc_setAssociatedObject(v, &visibilityKey, nil, OBJC_ASSOCIATION_ASSIGN);
            [_areas[k] removeObjectAtIndex:i];
            [self mineInvalidate];
            break;
        }
    }
}
- (void)setViews:(NSArray *)views inGravity:(NSInteger)g {
    for (NSView *v in [self viewsInGravity:g]) {
        [self removeArrangedSubview:v];
        [v removeFromSuperview];
    }
    for (NSView *v in views)
        [self addView:v inGravity:g];
}
- (void)willRemoveSubview:(NSView *)v {
    if (!_organizing)
        [self removeArrangedSubview:v];
    [super willRemoveSubview:v];
}
- (void)observeValueForKeyPath:(NSString *)key
                      ofObject:(id)o
                        change:(NSDictionary *)change
                       context:(void *)context {
    if (context == &visibilityKey)
        [self mineAttach:o];
    else
        [super observeValueForKeyPath:key ofObject:o change:change context:context];
}
- (void)setDetachesHiddenViews:(BOOL)b {
    _detachesHiddenViews = b;
    for (NSView *v in self.arrangedSubviews)
        [self mineAttach:v];
}
#define STACK_PROP(T, Name, prop)                                                                  \
    -(void)set##Name : (T)x {                                                                      \
        _##prop = x;                                                                               \
        [self mineInvalidate];                                                                     \
    }
STACK_PROP(NSUserInterfaceLayoutOrientation, Orientation, orientation)
    STACK_PROP(NSStackViewDistribution, Distribution, distribution)
        STACK_PROP(NSLayoutAttribute, Alignment, alignment) STACK_PROP(CGFloat, Spacing, spacing)
            STACK_PROP(NSEdgeInsets, EdgeInsets, edgeInsets)
#undef STACK_PROP
    - (NSSize)intrinsicContentSize {
    BOOL h = _orientation == NSUserInterfaceLayoutOrientationHorizontal;
    CGFloat main = 0, cross = 0, largest = 0;
    NSInteger count = 0;
    for (NSView *v in self.arrangedSubviews) {
        if (v.superview != self || v.hidden)
            continue;
        NSSize s = v.intrinsicContentSize;
        if (s.width < 0)
            s.width = v.frame.size.width;
        if (s.height < 0)
            s.height = v.frame.size.height;
        CGFloat a = h ? s.width : s.height, b = h ? s.height : s.width;
        main += a;
        if (a > largest)
            largest = a;
        if (b > cross)
            cross = b;
        count++;
    }
    if (_distribution == NSStackViewDistributionFillEqually)
        main = largest * count;
    if (count > 1)
        main += (count - 1) * _spacing;
    return NSMakeSize((h ? main : cross) + _edgeInsets.left + _edgeInsets.right,
                      (h ? cross : main) + _edgeInsets.top + _edgeInsets.bottom);
}
- (void)dealloc { // Foundation removes weak observer endpoints as the stack is destroyed.
    for (NSView *v in self.arrangedSubviews)
        objc_setAssociatedObject(v, &visibilityKey, nil, OBJC_ASSOCIATION_ASSIGN);
    for (int i = 0; i < 3; i++)
        [_areas[i] release];
    [super dealloc];
}
@end
