/* SPDX-License-Identifier: MIT */
#import "../Foundation/FoundationPrivate.h"
#import "AppKitPrivate.h"
#include <math.h>

NSToolbarItemIdentifier const NSToolbarSpaceItemIdentifier = @"NSToolbarSpaceItem";

@interface NSToolbar (MineItems)
- (void)mineItemChanged;
- (void)mineActivate:(NSToolbarItem *)item;
- (void)mineLoadItems;
@end
@interface NSToolbarItem (MineItem)
- (void)mineSetToolbar:(NSToolbar *)toolbar;
@end
@interface NSObject (MineToolbarValidation)
- (BOOL)validateUserInterfaceItem:(id)item;
@end

@implementation NSToolbarItem {
    NSString *_identifier;
    __weak NSToolbar *_toolbar;
    __weak id _target;
}
@synthesize label=_label, paletteLabel=_paletteLabel, toolTip=_toolTip, image=_image, view=_view,
    action=_action, enabled=_enabled, autovalidates=_autovalidates, minSize=_minSize, maxSize=_maxSize;
- (instancetype)initWithItemIdentifier:(NSToolbarItemIdentifier)identifier {
    if (!identifier) mineRaise(NSInvalidArgumentException, @"A toolbar item needs an identifier");
    if ((self=[super init])) {
        _identifier=[identifier copy]; _enabled=YES; _autovalidates=YES;
        _label=[@"" copy]; _paletteLabel=[@"" copy];
    }
    return self;
}
- (NSToolbarItemIdentifier)itemIdentifier { return _identifier; }
- (NSToolbar *)toolbar { return _toolbar; }
- (void)mineSetToolbar:(NSToolbar *)toolbar { _toolbar=toolbar; }
- (id)target { return _target; }
- (void)setTarget:(id)target { _target=target; [_toolbar mineItemChanged]; }
- (void)setAction:(SEL)action { _action=action; [_toolbar mineItemChanged]; }
- (void)setLabel:(NSString *)text {
    NSString *copy=[(text ?: @"") copy]; [_label release]; _label=copy;
    [_toolbar mineItemChanged];
}
- (void)setPaletteLabel:(NSString *)text {
    NSString *copy=[(text ?: @"") copy]; [_paletteLabel release]; _paletteLabel=copy;
}
- (void)setToolTip:(NSString *)text {
    NSString *copy=[text copy]; [_toolTip release]; _toolTip=copy;
}
- (void)setImage:(NSImage *)image {
    [image retain]; [_image release]; _image=image; [_toolbar mineItemChanged];
}
- (void)setView:(NSView *)view {
    if (view==_view) return;
    [view retain]; [_view removeFromSuperview]; [_view release]; _view=view;
    [_toolbar mineItemChanged];
}
- (void)setEnabled:(BOOL)value {
    if (_enabled==value) return;
    _enabled=value;
    if ([_view isKindOfClass:NSControl.class]) [(NSControl *)_view setEnabled:value];
    [_toolbar mineItemChanged];
}
- (void)setMinSize:(NSSize)size { _minSize=size; [_toolbar mineItemChanged]; }
- (void)setMaxSize:(NSSize)size { _maxSize=size; [_toolbar mineItemChanged]; }
- (void)validate {
    if (!_autovalidates || !_action) return;
    id target=[NSApplication.sharedApplication targetForAction:_action to:_target from:self];
    BOOL enabled=target!=nil;
    if (enabled && [target respondsToSelector:@selector(validateToolbarItem:)])
        enabled=[target validateToolbarItem:self];
    else if (enabled && [target respondsToSelector:@selector(validateUserInterfaceItem:)])
        enabled=[target validateUserInterfaceItem:self];
    self.enabled=enabled;
}
- (id)copyWithZone:(NSZone *)zone {
    NSToolbarItem *copy=[[[self class] alloc] initWithItemIdentifier:_identifier];
    copy.label=_label; copy.paletteLabel=_paletteLabel; copy.toolTip=_toolTip; copy.image=_image;
    copy.target=_target; copy.action=_action; copy.tag=self.tag; copy.enabled=_enabled;
    copy.autovalidates=_autovalidates; copy.minSize=_minSize; copy.maxSize=_maxSize;
    // Views have one parent. A copy has independent item state; callers can supply a new view.
    return copy;
}
- (void)dealloc {
    [_identifier release]; [_label release]; [_paletteLabel release]; [_toolTip release];
    [_image release]; [_view release]; [super dealloc];
}
@end

static BOOL flexible(NSToolbarItem *item) {
    return [item.itemIdentifier isEqual:NSToolbarFlexibleSpaceItemIdentifier];
}
static BOOL spacer(NSToolbarItem *item) {
    return flexible(item) || [item.itemIdentifier isEqual:NSToolbarSpaceItemIdentifier];
}
static NSSize customSize(NSToolbarItem *item) {
    NSSize size=item.view.frame.size, min=item.minSize, max=item.maxSize;
    if (min.width>0) size.width=min.width;
    if (min.height>0) size.height=min.height;
    if (max.width>0 && size.width>max.width) size.width=max.width;
    if (max.height>0 && size.height>max.height) size.height=max.height;
    return size;
}
@interface MineToolbarItemView : NSView {
    NSToolbarItem *_item;
    __weak NSToolbar *_toolbar;
    BOOL _pressed;
}
- (instancetype)initWithItem:(NSToolbarItem *)item toolbar:(NSToolbar *)toolbar;
- (void)mineLayoutCustomView;
@end
@implementation MineToolbarItemView
- (instancetype)initWithItem:(NSToolbarItem *)item toolbar:(NSToolbar *)toolbar {
    if ((self=[super initWithFrame:NSZeroRect])) { _item=[item retain]; _toolbar=toolbar; }
    return self;
}
- (void)mineLayoutCustomView {
    NSView *view=_item.view;
    for (NSView *old in self.subviews) if (old!=view) [old removeFromSuperview];
    if (!view) return;
    if (view.superview!=self) [self addSubview:view];
    NSSize size=customSize(_item);
    CGFloat labelHeight=(_toolbar.displayMode==NSToolbarDisplayModeDefault ||
        _toolbar.displayMode==NSToolbarDisplayModeIconAndLabel) ? 14 : 0;
    view.frame=NSMakeRect((NSWidth(self.bounds)-size.width)/2,
        labelHeight+(NSHeight(self.bounds)-labelHeight-size.height)/2,size.width,size.height);
}
- (void)drawRect:(NSRect)dirty {
    if (spacer(_item)) return;
    NSRect bounds=self.bounds;
    BOOL selected=[_toolbar.selectedItemIdentifier isEqual:_item.itemIdentifier];
    if (_pressed || selected) {
        [[NSColor colorWithCalibratedWhite:_pressed ? .65 : .79 alpha:1] setFill];
        NSRectFill(NSInsetRect(bounds,2,2));
    }
    BOOL label=_item.view ? (_toolbar.displayMode==NSToolbarDisplayModeDefault ||
        _toolbar.displayMode==NSToolbarDisplayModeIconAndLabel) :
        _toolbar.displayMode!=NSToolbarDisplayModeIconOnly;
    BOOL icon=!_item.view && _toolbar.displayMode!=NSToolbarDisplayModeLabelOnly;
    CGFloat imageSize=_toolbar.sizeMode==NSToolbarSizeModeSmall ? 20 : 24;
    if (icon && _item.image) {
        NSRect rect=NSMakeRect((NSWidth(bounds)-imageSize)/2,
                               (NSHeight(bounds)-imageSize+(label ? 14 : 0))/2,imageSize,imageSize);
        [_item.image drawInRect:rect fromRect:NSZeroRect operation:NSCompositeSourceOver
                      fraction:_item.enabled ? 1 : .4];
    }
    if (label) {
        NSDictionary *attributes=@{NSFontAttributeName:[NSFont systemFontOfSize:11],
            NSForegroundColorAttributeName:_item.enabled ? NSColor.blackColor : NSColor.grayColor};
        NSSize size=[_item.label sizeWithAttributes:attributes];
        CGFloat width=NSWidth(bounds)-8;
        if (size.width<width) width=size.width;
        [_item.label drawInRect:NSMakeRect((NSWidth(bounds)-width)/2,
            (icon || _item.view) ? 3 : (NSHeight(bounds)-size.height)/2,width,size.height) withAttributes:attributes];
    }
}
- (void)mouseDown:(NSEvent *)event {
    [_item validate];
    if (_item.enabled && !spacer(_item) && !_item.view) {
        _pressed=YES; self.needsDisplay=YES;
    }
}
- (void)mouseUp:(NSEvent *)event {
    BOOL invoke=_pressed && NSPointInRect([self convertPoint:event.locationInWindow fromView:nil],self.bounds);
    _pressed=NO; self.needsDisplay=YES;
    if (invoke) [_toolbar mineActivate:_item];
}
- (void)dealloc { [_item release]; [super dealloc]; }
@end

@interface MineToolbarView : NSView
@property(assign) NSToolbar *toolbar;
@end
@implementation MineToolbarView
- (void)drawRect:(NSRect)dirty {
    [[NSColor colorWithCalibratedWhite:.92 alpha:1] setFill]; NSRectFill(self.bounds);
    [NSColor.lightGrayColor setFill]; NSRectFill(NSMakeRect(0,0,NSWidth(self.bounds),1));
}
@end

@implementation NSToolbar {
    NSString *_identifier, *_selected;
    __weak id<NSToolbarDelegate> _delegate;
    __weak NSWindow *_window;
    NSMutableArray *_items;
    MineToolbarView *_view;
    BOOL _loaded, _visible, _restoringConfiguration;
    NSArray *_pendingIdentifiers;
}
@synthesize displayMode=_displayMode, sizeMode=_sizeMode;
- (instancetype)initWithIdentifier:(NSToolbarIdentifier)identifier {
    if (!identifier) mineRaise(NSInvalidArgumentException,@"A toolbar needs an identifier");
    if ((self=[super init])) {
        _identifier=[identifier copy]; _items=[NSMutableArray new]; _visible=YES;
        _view=[[MineToolbarView alloc] initWithFrame:NSZeroRect]; _view.toolbar=self;
    }
    return self;
}
- (NSToolbarIdentifier)identifier { return _identifier; }
- (id<NSToolbarDelegate>)delegate { return _delegate; }
- (void)setDelegate:(id<NSToolbarDelegate>)delegate {
    _delegate=delegate;
    if (!_items.count) _loaded=NO;
    if (_window) { [self mineLoadItems]; [self mineItemChanged]; }
}
- (void)mineLoadItems {
    if (_loaded) return;
    _loaded=YES;
    if (_pendingIdentifiers && _delegate) {
        NSArray *identifiers=[_pendingIdentifiers autorelease];
        _pendingIdentifiers=nil;
        [self setItemIdentifiers:identifiers];
        return;
    }
    if ([_delegate respondsToSelector:@selector(toolbarDefaultItemIdentifiers:)]) {
        NSArray *identifiers=[[_delegate toolbarDefaultItemIdentifiers:self] copy];
        for (NSString *identifier in identifiers)
            [self insertItemWithItemIdentifier:identifier atIndex:_items.count];
        [identifiers release];
    }
}
- (NSArray *)items { [self mineLoadItems]; return [[_items copy] autorelease]; }
- (NSArray *)itemIdentifiers {
    if (_pendingIdentifiers) return [[_pendingIdentifiers copy] autorelease];
    NSMutableArray *names=[NSMutableArray array];
    for (NSToolbarItem *item in self.items) [names addObject:item.itemIdentifier];
    return [[names copy] autorelease];
}
- (void)setItemIdentifiers:(NSArray *)identifiers {
    if (![identifiers isKindOfClass:NSArray.class]) return;
    for (id name in identifiers)
        if (![name isKindOfClass:NSString.class]) mineRaise(NSInvalidArgumentException,@"Invalid toolbar item identifier");
    if (!_delegate) { NSArray *copy=[identifiers copy]; [_pendingIdentifiers release]; _pendingIdentifiers=copy; return; }
    BOOL prior=_restoringConfiguration;
    _restoringConfiguration=YES;
    _loaded=YES;
    @try {
        while (_items.count) [self removeItemAtIndex:_items.count-1];
        for (NSString *name in identifiers) [self insertItemWithItemIdentifier:name atIndex:_items.count];
    } @finally { _restoringConfiguration=prior; [self mineItemChanged]; }
}
- (NSDictionary *)configurationDictionary {
    return @{@"TB Item Identifiers":self.itemIdentifiers, @"TB Display Mode":@(self.displayMode),
             @"TB Size Mode":@(self.sizeMode), @"TB Is Shown":@(self.visible)};
}
- (void)setConfigurationFromDictionary:(NSDictionary *)config {
    if (![config isKindOfClass:NSDictionary.class]) return;
    _restoringConfiguration=YES;
    @try {
        if (config[@"TB Item Identifiers"]) self.itemIdentifiers=config[@"TB Item Identifiers"];
        if (config[@"TB Display Mode"]) self.displayMode=[config[@"TB Display Mode"] unsignedIntegerValue];
        if (config[@"TB Size Mode"]) self.sizeMode=[config[@"TB Size Mode"] unsignedIntegerValue];
        if (config[@"TB Is Shown"]) self.visible=[config[@"TB Is Shown"] boolValue];
    } @finally { _restoringConfiguration=NO; [self mineItemChanged]; }
}
- (NSArray *)visibleItems {
    [self mineLayout];
    NSMutableArray *result=[NSMutableArray array];
    if (_visible) for (NSUInteger i=0;i<_items.count;++i)
        if (![[_view.subviews objectAtIndex:i] isHidden]) [result addObject:_items[i]];
    return [[result copy] autorelease];
}
- (void)insertItemWithItemIdentifier:(NSToolbarItemIdentifier)identifier atIndex:(NSInteger)index {
    [self mineLoadItems];
    if (index<0 || (NSUInteger)index>_items.count)
        mineRaise(NSRangeException,@"Invalid toolbar item index");
    NSToolbarItem *item=nil;
    if ([identifier isEqual:NSToolbarSpaceItemIdentifier] ||
        [identifier isEqual:NSToolbarFlexibleSpaceItemIdentifier])
        item=[[[NSToolbarItem alloc] initWithItemIdentifier:identifier] autorelease];
    else if ([_delegate respondsToSelector:@selector(toolbar:itemForItemIdentifier:willBeInsertedIntoToolbar:)])
        item=[_delegate toolbar:self itemForItemIdentifier:identifier willBeInsertedIntoToolbar:YES];
    if (!item) return;
    if (item.toolbar || ![item.itemIdentifier isEqual:identifier])
        mineRaise(NSInvalidArgumentException,@"Toolbar delegate returned an invalid item");
    [item mineSetToolbar:self]; [_items insertObject:item atIndex:index];
    MineToolbarItemView *view=[[[MineToolbarItemView alloc] initWithItem:item toolbar:self] autorelease];
    NSView *before=(NSUInteger)index<_view.subviews.count ? _view.subviews[index] : nil;
    [_view addSubview:view positioned:before ? NSWindowBelow : NSWindowAbove relativeTo:before];
    [self mineItemChanged];
}
- (void)removeItemAtIndex:(NSInteger)index {
    [self mineLoadItems];
    if (index<0 || (NSUInteger)index>=_items.count) mineRaise(NSRangeException,@"Invalid toolbar item index");
    NSToolbarItem *item=_items[index];
    if ([_selected isEqual:item.itemIdentifier]) self.selectedItemIdentifier=nil;
    [item mineSetToolbar:nil]; [_view.subviews[index] removeFromSuperview];
    [_items removeObjectAtIndex:index]; [self mineItemChanged];
}
- (NSToolbarItemIdentifier)selectedItemIdentifier { return _selected; }
- (void)setSelectedItemIdentifier:(NSToolbarItemIdentifier)identifier {
    NSString *copy=[identifier copy]; [_selected release]; _selected=copy; _view.needsDisplay=YES;
    for (NSView *view in _view.subviews) view.needsDisplay=YES;
}
- (void)mineActivate:(NSToolbarItem *)item {
    [item validate];
    if (!item.enabled || item.toolbar!=self) return;
    NSArray *selectable=[_delegate respondsToSelector:@selector(toolbarSelectableItemIdentifiers:)]
        ? [_delegate toolbarSelectableItemIdentifiers:self] : nil;
    if ([selectable containsObject:item.itemIdentifier]) self.selectedItemIdentifier=item.itemIdentifier;
    [NSApplication.sharedApplication sendAction:item.action to:item.target from:item];
}
- (void)validateVisibleItems {
    for (NSToolbarItem *item in self.visibleItems) if (!spacer(item)) [item validate];
}
- (void)setDisplayMode:(NSToolbarDisplayMode)mode { _displayMode=mode; [self mineItemChanged]; }
- (void)setSizeMode:(NSToolbarSizeMode)mode { _sizeMode=mode; [self mineItemChanged]; }
- (BOOL)isVisible { return _visible; }
- (void)setVisible:(BOOL)visible {
    if (_visible==visible) return;
    _visible=visible; _view.hidden=!visible; [self mineItemChanged];
}
- (NSWindow *)mineWindow { return _window; }
- (void)mineSetWindow:(NSWindow *)window { _window=window; if (window) [self mineLoadItems]; }
- (NSView *)mineView { return _view; }
- (CGFloat)mineHeight {
    if (!_visible) return 0;
    [self mineLoadItems];
    CGFloat height=16;
    BOOL label=_displayMode==NSToolbarDisplayModeDefault ||
        _displayMode==NSToolbarDisplayModeIconAndLabel;
    BOOL small=_sizeMode==NSToolbarSizeModeSmall;
    for (NSToolbarItem *item in _items) {
        if(spacer(item))continue;
        CGFloat h=item.view ? customSize(item).height+6 :
            item.image ? (small ? 24 : 28) : (small ? 30 : 38);
        if(label)h+=14;
        if(isfinite(h) && h>height)height=h;
    }
    return height;
}
- (void)mineItemChanged {
    if (_restoringConfiguration) return;
    _view.needsDisplay=YES;
    for (NSView *view in _view.subviews) view.needsDisplay=YES;
    [_window mineToolbarChanged];
}
- (void)mineLayout {
    [self mineLoadItems];
    NSEdgeInsets insets=_window ? [_window mineToolbarInsets] : NSEdgeInsetsZero;
    CGFloat width=NSWidth(_view.bounds)-insets.right, height=NSHeight(_view.bounds), occupied=16+insets.left;
    NSUInteger flexCount=0;
    NSMutableArray *widths=[NSMutableArray array];
    for (NSToolbarItem *item in _items) {
        CGFloat w;
        if (flexible(item)) { w=8; ++flexCount; }
        else if (spacer(item)) w=16;
        else if (item.view) w=customSize(item).width+8;
        else {
            w=_sizeMode==NSToolbarSizeModeSmall ? 40 : 48;
            if (_displayMode!=NSToolbarDisplayModeIconOnly) {
                CGFloat label=[item.label sizeWithAttributes:@{NSFontAttributeName:[NSFont systemFontOfSize:11]}].width+16;
                if (label>w) w=label;
            }
        }
        if (!isfinite(w) || w<0) w=0;
        [widths addObject:@(w)]; occupied+=w;
    }
    CGFloat extra=flexCount && width>occupied ? (width-occupied)/flexCount : 0, x=8+insets.left;
    for (NSUInteger i=0;i<_items.count;++i) {
        NSToolbarItem *item=_items[i]; MineToolbarItemView *view=(MineToolbarItemView *)_view.subviews[i];
        CGFloat w=[widths[i] doubleValue]+(flexible(item) ? extra : 0);
        view.frame=NSMakeRect(x,0,w,height); view.hidden=!_visible || x+w>width;
        [view mineLayoutCustomView]; x+=w;
    }
}
- (void)dealloc {
    for (NSToolbarItem *item in _items) [item mineSetToolbar:nil];
    [_view mineSetRootWindow:nil]; [_view release]; [_items release];
    [_pendingIdentifiers release]; [_identifier release]; [_selected release]; [super dealloc];
}
@end
