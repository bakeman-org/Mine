/* SPDX-License-Identifier: MIT */
#import "../Foundation/FoundationPrivate.h"
#import <AppKit/AppKit.h>
#include <sys/param.h>
#include <math.h>
@interface NSTabView (MineTabLayout)
- (void)mineShowTab:(NSTabViewItem *)item replacingView:(NSView *)old;
@end
@interface NSTabViewItem (MineTabOwner)
- (void)mineSetTabView:(NSTabView *)owner;
@end
@implementation NSTabViewItem {
    NSView *_view;
    __weak NSTabView *_owner;
    __weak NSView *_focus;
}
+ (instancetype)tabViewItemWithViewController:(NSViewController *)controller {
    if (![controller isKindOfClass:NSViewController.class]) return nil;
    NSTabViewItem *item=[[[self alloc] initWithIdentifier:controller] autorelease];
    item.viewController=controller; item.label=controller.title ?: @"";
    return item;
}
- (instancetype)init {
    return [self initWithIdentifier:nil];
}
- (instancetype)initWithIdentifier:(id)i {
    if ((self = [super init])) {
        _identifier = [i retain];
        _label = [@"" copy];
        _view = [NSView new];
    }
    return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [self initWithIdentifier:[coder decodeObjectForKey:@"NSIdentifier"]])) {
        NSString *label = [coder decodeObjectForKey:@"NSLabel"];
        if (label) self.label = label;
        NSView *view = [coder decodeObjectForKey:@"NSView"];
        if (view) self.view = view;
        self.viewController = [coder decodeObjectForKey:@"NSViewController"];
        self.image = [coder decodeObjectForKey:@"NSImage"];
        self.toolTip = [coder decodeObjectForKey:@"NSToolTip"];
        _focus = [coder decodeObjectForKey:@"NSInitialFirstResponder"];
        // Decode this last: its item list can refer back to this item.
        _owner = [coder decodeObjectForKey:@"NSTabView"];
    }
    return self;
}
- (NSTabView *)tabView {
    return _owner;
}
- (void)mineSetTabView:(NSTabView *)owner {
    _owner = owner;
}
- (NSView *)initialFirstResponder {
    return _focus;
}
- (void)setInitialFirstResponder:(NSView *)v {
    _focus = v;
}
- (NSTabState)tabState {
    return _owner.selectedTabViewItem == self ? NSSelectedTab : NSBackgroundTab;
}
- (void)setLabel:(NSString *)label {
    NSString *next = [(label ?: @"") copy];
    [_label release];
    _label = next;
    _owner.needsLayout = YES;
    [_owner setNeedsDisplay:YES];
}
- (void)setView:(NSView *)view {
    if (_viewController) {
        NSView *old = _owner.selectedTabViewItem == self ? self.view : nil;
        _viewController.view = view;
        if (_owner.selectedTabViewItem == self) [_owner mineShowTab:self replacingView:old];
        return;
    }
    if (view == _view)
        return;
    [view retain];
    NSView *old = _view;
    _view = view;
    if (_owner.selectedTabViewItem == self)
        [_owner mineShowTab:self replacingView:old];
    [old release];
}
- (NSView *)view { return _viewController ? _viewController.view : _view; }
- (void)setViewController:(NSViewController *)controller {
    if (_viewController == controller) return;
    BOOL showing = _owner.selectedTabViewItem == self;
    NSView *old = showing ? [self.view retain] : nil;
    [controller retain]; [_viewController release]; _viewController = controller;
    if (showing) [_owner mineShowTab:self replacingView:old];
    [old release];
}
- (void)dealloc {
    [_label release];
    [_identifier release];
    [_view release];
    [_viewController release]; [_image release]; [_toolTip release];
    [super dealloc];
}
@end
@implementation NSTabView {
    NSMutableArray *_items;
    NSTabViewItem *_selected;
    __weak id<NSTabViewDelegate> _tabDelegate;
}
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (void)_commonInit {
    if (_items) return;
    _items = [NSMutableArray new];
    _font = [[NSFont systemFontOfSize:0] retain];
    _drawsBackground = YES;
    _allowsTruncatedLabels = YES;
}
- (instancetype)initWithFrame:(NSRect)f {
    if ((self = [super initWithFrame:f])) [self _commonInit];
    return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [super initWithCoder:coder])) {
        NSFont *font = [coder decodeObjectForKey:@"NSFont"];
        if (font) { [font retain];[_font release];_font = font; }
        if ([coder containsValueForKey:@"NSTvFlags"]) {
            NSUInteger flags = [coder decodeIntegerForKey:@"NSTvFlags"];
            NSUInteger type = flags & 7;
            if (type <= NSNoTabsNoBorder) _tabViewType = type;
            _controlSize = (flags >> 27) & 3;
        }
        if ([coder containsValueForKey:@"NSDrawsBackground"])
            _drawsBackground = [coder decodeBoolForKey:@"NSDrawsBackground"];
        if ([coder containsValueForKey:@"NSAllowTruncatedLabels"])
            _allowsTruncatedLabels = [coder decodeBoolForKey:@"NSAllowTruncatedLabels"];
        NSArray *items = [coder decodeObjectForKey:@"NSTabViewItems"];
        for (NSTabViewItem *item in items) {
            if (![item isKindOfClass:NSTabViewItem.class])
                mineRaise(NSInvalidUnarchiveOperationException, @"Invalid archived tab item");
            [_items addObject:item];
            [item mineSetTabView:self];
        }
        NSTabViewItem *selected = [coder decodeObjectForKey:@"NSSelectedTabViewItem"];
        if (![_items containsObject:selected]) selected = _items.firstObject;
        _selected = selected;
        for (NSTabViewItem *item in _items)
            if (item != selected && item.view.superview == self)
                [item.view removeFromSuperview];
        if (selected) [self mineShowTab:selected replacingView:nil];
        self.needsLayout = YES;
    }
    return self;
}
- (BOOL)isFlipped {
    return YES;
}
- (NSEdgeInsets)alignmentRectInsets {
    // Public AppKit geometry oracle: the bezel's visible alignment edges lie
    // inside its decoration, independently of the selected content rectangle.
    static const NSEdgeInsets metrics[5][3]={
        {{6,7,10,7},{3,7,10,7},{2,7,10,7}},
        {{4,5,10,7},{4,3,10,7},{4,2,10,7}},
        {{4,7,6,7},{4,7,5,7},{4,7,2,7}},
        {{4,7,10,6},{4,7,10,5},{4,7,10,2}},
        {{2,4,4,4},{2,3,4,3},{2,3,4,3}}
    };
    if (_tabViewType>=NSNoTabsLineBorder || _controlSize>NSControlSizeMini)
        return NSEdgeInsetsZero;
    return metrics[_tabViewType][_controlSize];
}
- (BOOL)acceptsFirstResponder {
    return YES;
}
- (id<NSTabViewDelegate>)delegate {
    return _tabDelegate;
}
- (void)setDelegate:(id<NSTabViewDelegate>)v {
    _tabDelegate = v;
}
- (NSArray *)tabViewItems {
    return [[_items copy] autorelease];
}
- (NSInteger)numberOfTabViewItems {
    return _items.count;
}
- (NSTabViewItem *)selectedTabViewItem {
    return _selected;
}
- (NSTabViewItem *)tabViewItemAtIndex:(NSInteger)i {
    return [_items objectAtIndex:(NSUInteger)i];
}
- (NSInteger)indexOfTabViewItem:(NSTabViewItem *)item {
    return [_items indexOfObject:item];
}
- (NSInteger)indexOfTabViewItemWithIdentifier:(id)identifier {
    NSInteger i = 0;
    for (NSTabViewItem *v in _items) {
        if (v.identifier == identifier || [v.identifier isEqual:identifier])
            return i;
        i++;
    }
    return NSNotFound;
}
- (void)mineCountChanged {
    self.needsLayout = YES;
    [self setNeedsDisplay:YES];
    if ([_tabDelegate respondsToSelector:@selector(tabViewDidChangeNumberOfTabViewItems:)])
        [_tabDelegate tabViewDidChangeNumberOfTabViewItems:self];
}
- (void)addTabViewItem:(NSTabViewItem *)v {
    [self insertTabViewItem:v atIndex:_items.count];
}
- (void)insertTabViewItem:(NSTabViewItem *)v atIndex:(NSInteger)i {
    if (!v || i < 0 || (NSUInteger)i > _items.count)
        mineRaise(NSInvalidArgumentException, @"Invalid tab insertion");
    if (v.tabView)
        mineRaise(NSInvalidArgumentException, @"Tab item already belongs to a tab view");
    [_items insertObject:v atIndex:i];
    [v mineSetTabView:self];
    [self mineCountChanged];
    if (!_selected && v.tabView == self)
        [self selectTabViewItem:v];
}
- (void)removeTabViewItem:(NSTabViewItem *)v {
    NSUInteger i = [_items indexOfObject:v];
    if (i == NSNotFound)
        return;
    if (v == _selected) {
        _selected = nil;
        [v.view removeFromSuperview];
    }
    [v mineSetTabView:nil];
    [_items removeObjectAtIndex:i];
    [self mineCountChanged];
    if (!_selected && _items.count)
        [self selectTabViewItem:_items[i < _items.count ? i : _items.count - 1]];
}
- (CGFloat)mineLabelWidth:(NSTabViewItem *)v {
    NSUInteger index = [_items indexOfObjectIdenticalTo:v];
    CGFloat caps = index == 0 || index + 1 == _items.count ? 26 : 22;
    return ceil([v.label sizeWithAttributes:@{NSFontAttributeName : _font}].width + caps);
}
- (CGFloat)mineSizeReduction {
    return _controlSize == NSControlSizeSmall ? 4 : _controlSize == NSControlSizeMini ? 5 : 0;
}
- (NSRect)contentRect {
    NSRect b = self.bounds;
    if (_tabViewType == NSNoTabsNoBorder) return b;
    if (_tabViewType == NSNoTabsLineBorder) return NSInsetRect(b, 1, 1);
    // Measured through native public contentRect for the bezel styles. These
    // are layout insets in view coordinates, independent of label font width.
    CGFloat left=10, top=7, right=10, bottom=13;
    CGFloat reduction=[self mineSizeReduction];
    switch (_tabViewType) {
    case NSTopTabsBezelBorder:
        top += 26-reduction;
        break;
    case NSLeftTabsBezelBorder:
        left += 22-reduction;
        break;
    case NSBottomTabsBezelBorder:
        bottom += 18-reduction;
        break;
    case NSRightTabsBezelBorder:
        right += 21-reduction;
        break;
    default:
        break;
    }
    return NSMakeRect(NSMinX(b)+left,NSMinY(b)+top,
                      MAX(0,NSWidth(b)-left-right),MAX(0,NSHeight(b)-top-bottom));
}
- (NSRect)mineRectOfTab:(NSInteger)i {
    if (_tabViewType > NSRightTabsBezelBorder || i < 0 || i >= (NSInteger)_items.count)
        return NSZeroRect;
    NSRect b = self.bounds;
    BOOL vertical = _tabViewType == NSLeftTabsBezelBorder || _tabViewType == NSRightTabsBezelBorder;
    CGFloat total=0,offset=0;
    for (NSUInteger k=0;k<_items.count;++k) {
        CGFloat length=[self mineLabelWidth:_items[k]];
        total+=length;if(k<(NSUInteger)i)offset+=length;
    }
    CGFloat available=vertical ? NSHeight(b) : NSWidth(b);
    CGFloat factor=_allowsTruncatedLabels && total>available ? available/total : 1;
    CGFloat start=MAX(0,floor((available-total*factor)/2));
    CGFloat length=[self mineLabelWidth:_items[i]]*factor;
    CGFloat edge=_controlSize==NSControlSizeSmall ? 3 : _controlSize==NSControlSizeMini ? 2 : 5;
    if (vertical)
        return NSIntersectionRect(b,NSMakeRect(_tabViewType==NSLeftTabsBezelBorder ? NSMinX(b)+4 : NSMaxX(b)-28,
            NSMinY(b)+start+offset*factor,24,length));
    return NSIntersectionRect(
        b, NSMakeRect(NSMinX(b)+start+offset*factor,
                      _tabViewType == NSTopTabsBezelBorder ? NSMinY(b)+edge : NSMaxY(b)-28,
                      length,24));
}
- (NSTabViewItem *)tabViewItemAtPoint:(NSPoint)p {
    for (NSUInteger i = 0; i < _items.count; i++)
        if (NSPointInRect(p, [self mineRectOfTab:i]))
            return _items[i];
    return nil;
}
- (void)setFont:(NSFont *)f {
    [f retain];
    [_font release];
    _font = f ?: [[NSFont systemFontOfSize:0] retain];
    self.needsLayout = YES;
    [self setNeedsDisplay:YES];
}
- (void)setTabViewType:(NSTabViewType)t {
    if (t>NSNoTabsNoBorder) mineRaise(NSInvalidArgumentException,@"Invalid tab view type");
    if (_tabViewType==t) return;
    _tabViewType = t;
    self.needsLayout = YES;
    [self setNeedsDisplay:YES];
}
- (void)setControlSize:(NSControlSize)size {
    if (_controlSize==size) return;
    _controlSize=size;self.needsLayout=YES;self.needsDisplay=YES;
}
- (void)setDrawsBackground:(BOOL)draws {
    if (_drawsBackground==draws) return;
    _drawsBackground=draws;self.needsDisplay=YES;
}
- (void)setAllowsTruncatedLabels:(BOOL)allows {
    if (_allowsTruncatedLabels==allows) return;
    _allowsTruncatedLabels=allows;self.needsDisplay=YES;
}
- (void)mineShowTab:(NSTabViewItem *)v replacingView:(NSView *)old {
    NSResponder *first = self.window.firstResponder;
    BOOL focus = [first isKindOfClass:NSView.class] && [(NSView *)first isDescendantOf:old];
    if (old.superview == self)
        [old removeFromSuperview];
    NSView *view = v.view;
    if (view) {
        [self addSubview:view];
        view.frame = self.contentRect;
    }
    if (focus && [v.initialFirstResponder isDescendantOf:view])
        [self.window makeFirstResponder:v.initialFirstResponder];
    [self setNeedsDisplay:YES];
}
- (void)selectTabViewItem:(NSTabViewItem *)v {
    if (!v || v == _selected || v.tabView != self)
        return;
    // A delegate may remove this item while deciding whether to select it.
    [[v retain] autorelease];
    if ([_tabDelegate respondsToSelector:@selector(tabView:shouldSelectTabViewItem:)] &&
        ![_tabDelegate tabView:self shouldSelectTabViewItem:v])
        return;
    if ([_tabDelegate respondsToSelector:@selector(tabView:willSelectTabViewItem:)])
        [_tabDelegate tabView:self willSelectTabViewItem:v];
    if (v.tabView != self || v == _selected)
        return;
    NSView *old = _selected.view;
    _selected = v;
    [self mineShowTab:v replacingView:old];
    if ([_tabDelegate respondsToSelector:@selector(tabView:didSelectTabViewItem:)])
        [_tabDelegate tabView:self didSelectTabViewItem:v];
}
- (void)selectTabViewItemAtIndex:(NSInteger)i {
    if (i >= 0 && (NSUInteger)i < _items.count)
        [self selectTabViewItem:_items[i]];
}
- (void)selectTabViewItemWithIdentifier:(id)i {
    [self selectTabViewItemAtIndex:[self indexOfTabViewItemWithIdentifier:i]];
}
- (void)takeSelectedTabViewItemFromSender:(id)sender {
    if ([sender respondsToSelector:@selector(indexOfSelectedItem)])
        [self selectTabViewItemAtIndex:[sender indexOfSelectedItem]];
    else if ([sender isKindOfClass:NSMatrix.class])
        [self selectTabViewItemAtIndex:[[(NSMatrix *)sender cells]
            indexOfObjectIdenticalTo:[(NSMatrix *)sender selectedCell]]];
}
- (void)selectFirstTabViewItem:(id)s {
    [self selectTabViewItem:_items.firstObject];
}
- (void)selectLastTabViewItem:(id)s {
    [self selectTabViewItem:_items.lastObject];
}
- (void)selectNextTabViewItem:(id)s {
    if (_selected)
        [self selectTabViewItemAtIndex:[self indexOfTabViewItem:_selected] + 1];
    else
        [self selectFirstTabViewItem:s];
}
- (void)selectPreviousTabViewItem:(id)s {
    if (_selected)
        [self selectTabViewItemAtIndex:[self indexOfTabViewItem:_selected] - 1];
}
- (void)_layoutTabs {
    self.needsLayout=YES;
    self.needsDisplay=YES;
    [self _resizeSelectedTabViewItem];
}
- (void)layout {
    [super layout];
    [self _resizeSelectedTabViewItem];
}
- (void)_resizeSelectedTabViewItem {
    NSView *view=_selected.view;
    NSRect before=view.frame,wanted=self.contentRect;
    // The constraint solver quantizes frames to 1e-7. A smaller difference
    // must not repeatedly invalidate the enclosing layout through this view.
    if (view && (fabs(before.origin.x-wanted.origin.x)>1e-7 ||
        fabs(before.origin.y-wanted.origin.y)>1e-7 ||
        fabs(before.size.width-wanted.size.width)>1e-7 ||
        fabs(before.size.height-wanted.size.height)>1e-7)) view.frame=wanted;
}
- (void)mouseDown:(NSEvent *)e {
    NSTabViewItem *v = [self tabViewItemAtPoint:[self convertPoint:e.locationInWindow
                                                          fromView:nil]];
    if (v)
        [self selectTabViewItem:v];
    else
        [super mouseDown:e];
}
- (void)keyDown:(NSEvent *)e {
    if (e.keyCode == 123 || e.keyCode == 126)
        [self selectPreviousTabViewItem:self];
    else if (e.keyCode == 124 || e.keyCode == 125)
        [self selectNextTabViewItem:self];
    else
        [super keyDown:e];
}
- (void)drawRect:(NSRect)dirty {
    if (_tabViewType==NSNoTabsNoBorder) return;
    if (_tabViewType==NSNoTabsLineBorder) {
        [NSColor.separatorColor set];NSFrameRect(self.bounds);return;
    }
    NSRect body=NSInsetRect(self.bounds,7,7);
    if (_tabViewType==NSTopTabsBezelBorder) {body.origin.y+=8;body.size.height=MAX(0,body.size.height-8);}
    else if (_tabViewType==NSBottomTabsBezelBorder) body.size.height=MAX(0,body.size.height-8);
    else if (_tabViewType==NSLeftTabsBezelBorder) {body.origin.x+=8;body.size.width=MAX(0,body.size.width-8);}
    else if (_tabViewType==NSRightTabsBezelBorder) body.size.width=MAX(0,body.size.width-8);
    NSBezierPath *bezel=[NSBezierPath bezierPathWithRoundedRect:body xRadius:4 yRadius:4];
    if (_drawsBackground) {[[NSColor colorWithCalibratedWhite:.90 alpha:1] setFill];[bezel fill];}
    [[NSColor colorWithCalibratedWhite:.80 alpha:1] setStroke];[bezel stroke];
    if (_tabViewType>NSRightTabsBezelBorder || !_items.count) return;
    NSRect first=[self mineRectOfTab:0],last=[self mineRectOfTab:_items.count-1];
    NSRect strip=NSUnionRect(first,last);
    NSBezierPath *outline=[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(strip,.5,.5) xRadius:5 yRadius:5];
    [[NSColor colorWithCalibratedWhite:.87 alpha:1] setFill];[outline fill];
    for (NSUInteger i = 0; i < _items.count; i++) {
        NSRect r = [self mineRectOfTab:i];
        if (NSIsEmptyRect(NSIntersectionRect(dirty, r)))
            continue;
        NSTabViewItem *item = _items[i];
        if (item==_selected) {
            NSBezierPath *selected=[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(r,.5,1) xRadius:5 yRadius:5];
            [NSColor.whiteColor setFill];[selected fill];
            [[NSColor colorWithCalibratedWhite:.73 alpha:1] setStroke];[selected stroke];
        }
        NSDictionary *attributes=@{NSFontAttributeName:_font,NSForegroundColorAttributeName:NSColor.labelColor};
        NSSize label=[item.label sizeWithAttributes:attributes];
        NSRect text=NSMakeRect(NSMidX(r)-label.width/2,NSMidY(r)-label.height/2,label.width,label.height);
        [NSGraphicsContext saveGraphicsState];NSRectClip(r);
        if (_tabViewType==NSLeftTabsBezelBorder || _tabViewType==NSRightTabsBezelBorder) {
            NSAffineTransform *rotate=[NSAffineTransform transform];
            [rotate translateXBy:NSMidX(r) yBy:NSMidY(r)];
            [rotate rotateByDegrees:_tabViewType==NSLeftTabsBezelBorder ? -90 : 90];
            [rotate concat];text=NSMakeRect(-label.width/2,-label.height/2,label.width,label.height);
        }
        [item.label drawInRect:text withAttributes:attributes];
        [NSGraphicsContext restoreGraphicsState];
    }
    [[NSColor colorWithCalibratedWhite:.80 alpha:1] setStroke];[outline stroke];
}
- (void)dealloc {
    for (NSTabViewItem *v in _items)
        [v mineSetTabView:nil];
    [_items release];
    [_font release];
    [super dealloc];
}
@end
