/* SPDX-License-Identifier: MIT */
#import "../Foundation/FoundationPrivate.h"
#import "AppKitPrivate.h"

@implementation NSTabViewController {
    NSTabView *_tabView;
    NSToolbar *_tabToolbar;
    BOOL _switchingItems;
}
- (instancetype)initWithNibName:(NSString *)name bundle:(NSBundle *)bundle {
    if ((self=[super initWithNibName:name bundle:bundle])) _canPropagateSelectedChildViewControllerTitle=YES;
    return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self=[super initWithCoder:coder])) {
        if ([coder containsValueForKey:@"NSTabStyle"]) self.tabStyle=[coder decodeIntegerForKey:@"NSTabStyle"];
        self.transitionOptions=[coder decodeIntegerForKey:@"NSTransitionOptions"];
        NSTabView *tab=[coder decodeObjectForKey:@"NSTabView"];
        if (tab) self.tabView=tab;
        NSArray *items=[coder decodeObjectForKey:@"NSTabViewItems"];
        if (items) self.tabViewItems=items;
        if ([coder containsValueForKey:@"NSSelectedTabViewItemIndex"]) self.selectedTabViewItemIndex=[coder decodeIntegerForKey:@"NSSelectedTabViewItemIndex"];
    }
    return self;
}
- (void)loadView {
    if (self.nibName.length) { [super loadView]; return; }
    if (!_tabView) _tabView=[[NSTabView alloc] initWithFrame:NSMakeRect(0,0,480,320)];
    self.view=_tabView;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    if (!_tabView && [self.view isKindOfClass:NSTabView.class]) _tabView=[(NSTabView *)self.view retain];
    if (_tabView) { _tabView.delegate=self; [self mineApplyTabStyle]; }
}
- (NSTabView *)tabView {
    if (!_tabView) (void)self.view;
    if (!_tabView) {
        _tabView=[[NSTabView alloc] initWithFrame:self.view.bounds];
        _tabView.autoresizingMask=NSViewWidthSizable|NSViewHeightSizable;
        [self.view addSubview:_tabView]; _tabView.delegate=self;
        [self mineApplyTabStyle];
    }
    return _tabView;
}
- (void)setTabView:(NSTabView *)view {
    if (view==_tabView || ![view isKindOfClass:NSTabView.class]) return;
    NSTabView *old=_tabView;
    _tabView=[view retain]; _tabView.delegate=self;
    old.delegate=nil;
    if (!self.isViewLoaded || self.view==old) self.view=view;
    else {
        [old removeFromSuperview];
        view.frame=self.view.bounds; view.autoresizingMask=NSViewWidthSizable|NSViewHeightSizable;
        [self.view addSubview:view];
    }
    [old release]; [self mineApplyTabStyle];
}
- (void)setTabStyle:(NSTabViewControllerTabStyle)style { _tabStyle=style; [self mineApplyTabStyle]; }
- (void)mineApplyTabStyle {
    if (!_tabView) return;
    switch (_tabStyle) {
        case NSTabViewControllerTabStyleSegmentedControlOnBottom: _tabView.tabViewType=NSBottomTabsBezelBorder; break;
        case NSTabViewControllerTabStyleUnspecified: _tabView.tabViewType=NSNoTabsNoBorder; break;
        default: _tabView.tabViewType=NSTopTabsBezelBorder; break;
    }
    NSWindow *window=_tabView.window;
    if (_tabStyle==NSTabViewControllerTabStyleToolbar && window && (!window.toolbar || window.toolbar==_tabToolbar)) {
        if (!_tabToolbar) {
            _tabToolbar=[[NSToolbar alloc] initWithIdentifier:[NSString stringWithFormat:@"%@-Tabs",NSStringFromClass(self.class)]];
            _tabToolbar.delegate=self; _tabToolbar.displayMode=NSToolbarDisplayModeIconAndLabel;
        }
        if (window.toolbar!=_tabToolbar) window.toolbar=_tabToolbar;
        _tabView.tabViewType=NSNoTabsNoBorder;
        [self mineRefreshToolbar];
    } else if (window && window.toolbar==_tabToolbar && _tabToolbar) window.toolbar=nil;
}
- (void)viewWillAppear { [super viewWillAppear]; [self mineApplyTabStyle]; }
- (NSArray *)tabViewItems { return self.tabView.tabViewItems; }
- (void)setTabViewItems:(NSArray *)items {
    NSArray *copy=[[items copy] autorelease];
    for (id item in copy) if (![item isKindOfClass:NSTabViewItem.class]) mineRaise(NSInvalidArgumentException,@"Expected a tab view item");
    _switchingItems=YES;
    @try {
        for (NSTabViewItem *item in self.tabView.tabViewItems) [self.tabView removeTabViewItem:item];
        for (NSTabViewItem *item in copy) [self.tabView addTabViewItem:item];
    } @finally { _switchingItems=NO; }
    [self mineRefreshToolbar];
}
- (NSInteger)selectedTabViewItemIndex { return [self.tabView indexOfTabViewItem:self.tabView.selectedTabViewItem]; }
- (void)setSelectedTabViewItemIndex:(NSInteger)index { [self.tabView selectTabViewItemAtIndex:index]; }
- (void)addTabViewItem:(NSTabViewItem *)item { [self insertTabViewItem:item atIndex:self.tabView.numberOfTabViewItems]; }
- (void)insertTabViewItem:(NSTabViewItem *)item atIndex:(NSInteger)index { [self.tabView insertTabViewItem:item atIndex:index]; }
- (void)removeTabViewItem:(NSTabViewItem *)item { [self.tabView removeTabViewItem:item]; }
- (NSArray *)childViewControllers {
    NSMutableArray *children=[NSMutableArray array];
    for (NSTabViewItem *item in self.tabViewItems) if (item.viewController) [children addObject:item.viewController];
    return [[children copy] autorelease];
}
- (NSTabViewItem *)tabViewItemForViewController:(NSViewController *)controller {
    for (NSTabViewItem *item in self.tabViewItems) if (item.viewController==controller) return item;
    return nil;
}
- (void)addChildViewController:(NSViewController *)controller { [self addTabViewItem:[NSTabViewItem tabViewItemWithViewController:controller]]; }
- (void)insertChildViewController:(NSViewController *)controller atIndex:(NSInteger)index {
    [self insertTabViewItem:[NSTabViewItem tabViewItemWithViewController:controller] atIndex:index];
}
- (void)removeChildViewControllerAtIndex:(NSInteger)index {
    NSArray *children=self.childViewControllers;
    if (index<0 || (NSUInteger)index>=children.count) mineRaise(NSRangeException,@"Tab controller index out of range");
    [self removeTabViewItem:[self tabViewItemForViewController:children[index]]];
}
- (BOOL)tabView:(NSTabView *)view shouldSelectTabViewItem:(NSTabViewItem *)item { return YES; }
- (void)tabView:(NSTabView *)view willSelectTabViewItem:(NSTabViewItem *)item { [self willChangeValueForKey:@"selectedTabViewItemIndex"]; }
- (void)tabView:(NSTabView *)view didSelectTabViewItem:(NSTabViewItem *)item {
    [self didChangeValueForKey:@"selectedTabViewItemIndex"];
    if (_canPropagateSelectedChildViewControllerTitle && item.viewController.title.length) self.title=item.viewController.title;
    NSUInteger index=[view indexOfTabViewItem:item];
    _tabToolbar.selectedItemIdentifier=[NSString stringWithFormat:@"tab-%lu",(unsigned long)index];
    if (_transitionOptions & NSViewControllerTransitionCrossfade) {
        NSView *current=item.view;
        CGFloat alpha=current.alphaValue;
        current.alphaValue=0;
        [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) { context.duration=.18; current.animator.alphaValue=alpha; }
                           completionHandler:nil];
    }
}
- (void)tabViewDidChangeNumberOfTabViewItems:(NSTabView *)view { if (!_switchingItems) [self mineRefreshToolbar]; }
- (NSArray *)toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar {
    NSMutableArray *keys=[NSMutableArray array];
    for (NSInteger i=0;i<_tabView.numberOfTabViewItems;++i) [keys addObject:[NSString stringWithFormat:@"tab-%ld",(long)i]];
    return keys;
}
- (NSArray *)toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar { return [self toolbarAllowedItemIdentifiers:toolbar]; }
- (NSArray *)toolbarSelectableItemIdentifiers:(NSToolbar *)toolbar { return [self toolbarAllowedItemIdentifiers:toolbar]; }
- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar itemForItemIdentifier:(NSString *)identifier willBeInsertedIntoToolbar:(BOOL)inserted {
    if (![identifier hasPrefix:@"tab-"]) return nil;
    NSInteger index=[[identifier substringFromIndex:4] integerValue];
    if (index<0 || index>=_tabView.numberOfTabViewItems) return nil;
    NSTabViewItem *tab=[_tabView tabViewItemAtIndex:index];
    NSToolbarItem *item=[[[NSToolbarItem alloc] initWithItemIdentifier:identifier] autorelease];
    item.label=tab.label; item.paletteLabel=tab.label; item.image=tab.image; item.toolTip=tab.toolTip;
    item.tag=index; item.target=self; item.action=@selector(mineSelectToolbarTab:); item.autovalidates=NO;
    return item;
}
- (void)mineSelectToolbarTab:(NSToolbarItem *)item { self.selectedTabViewItemIndex=item.tag; }
- (void)mineRefreshToolbar {
    if (!_tabToolbar) return;
    for (NSInteger i=_tabToolbar.items.count-1;i>=0;--i) [_tabToolbar removeItemAtIndex:i];
    NSInteger index=0;
    for (NSString *key in [self toolbarDefaultItemIdentifiers:_tabToolbar]) [_tabToolbar insertItemWithItemIdentifier:key atIndex:index++];
    NSInteger selected=self.selectedTabViewItemIndex;
    if (selected!=(NSInteger)NSNotFound) _tabToolbar.selectedItemIdentifier=[NSString stringWithFormat:@"tab-%ld",(long)selected];
}
- (void)dealloc {
    _tabView.delegate=nil; _tabToolbar.delegate=nil; [_tabView release]; [_tabToolbar release]; [super dealloc];
}
@end
