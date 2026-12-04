/* SPDX-License-Identifier: MIT */
#import "../Foundation/FoundationPrivate.h"
#import "AppKitPrivate.h"
#import "MineMenuSession.h"
#import <objc/message.h>
#import <Foundation/NSUserDefaults.h>

static BOOL usesUserKeyEquivalents = YES;
static NSDictionary *userKeyEquivalents;
static BOOL userKeyEquivalentsObserved;
static NSDictionary *userKeys(void) {
    @synchronized(NSMenuItem.class) {
        if (!userKeyEquivalentsObserved) {
            [NSNotificationCenter.defaultCenter addObserver:NSMenuItem.class
                selector:@selector(mineUserKeyEquivalentsChanged:)
                name:NSUserDefaultsDidChangeNotification object:NSUserDefaults.standardUserDefaults];
            userKeyEquivalentsObserved=YES;
        }
        if (!userKeyEquivalents)
            userKeyEquivalents=[[NSUserDefaults.standardUserDefaults dictionaryForKey:@"NSUserKeyEquivalents"] copy] ?: [NSDictionary new];
        return [[userKeyEquivalents retain] autorelease];
    }
}
static NSString *userKey(NSMenuItem *item,NSEventModifierFlags *modifiers) {
    id encoded=userKeys()[item.title];
    if (![encoded isKindOfClass:NSString.class]) return nil;
    NSUInteger offset=0;
    NSEventModifierFlags flags=0;
    // User defaults encode the modifiers before the actual Unicode key. Leave
    // the final character intact, so punctuation can itself be the shortcut.
    while (offset+1<[encoded length]) {
        switch ([encoded characterAtIndex:offset]) {
        case '@':flags|=NSEventModifierFlagCommand;break;
        case '^':flags|=NSEventModifierFlagControl;break;
        case '~':flags|=NSEventModifierFlagOption;break;
        case '$':flags|=NSEventModifierFlagShift;break;
        default:goto parsed;
        }
        ++offset;
    }
parsed:
    if (modifiers) *modifiers=flags;
    return [encoded substringFromIndex:offset];
}

NSNotificationName const NSMenuDidBeginTrackingNotification=@"NSMenuDidBeginTrackingNotification";
NSNotificationName const NSMenuDidEndTrackingNotification=@"NSMenuDidEndTrackingNotification";
NSNotificationName const NSMenuDidAddItemNotification=@"NSMenuDidAddItemNotification";
NSNotificationName const NSMenuDidChangeItemNotification=@"NSMenuDidChangeItemNotification";
NSNotificationName const NSMenuDidRemoveItemNotification=@"NSMenuDidRemoveItemNotification";
NSNotificationName const NSMenuWillSendActionNotification=@"NSMenuWillSendActionNotification";
NSNotificationName const NSMenuDidSendActionNotification=@"NSMenuDidSendActionNotification";

static void postItemChange(NSMenu *menu,NSNotificationName name,NSInteger index) {
    [NSNotificationCenter.defaultCenter postNotificationName:name object:menu userInfo:@{@"NSMenuItemIndex":@(index)}];
}

@interface NSMenuItem () {
  @package
    __weak NSMenu *_parent;
    __weak id _target;
    BOOL _separator;
}
@end
@interface NSMenu () {
  @package
    __weak NSMenuItem *_owner;
    __weak id<NSMenuDelegate> _delegate;
    NSMutableArray *_items;
}
@end
@implementation NSMenuItem
+ (BOOL)usesUserKeyEquivalents {
    return __atomic_load_n(&usesUserKeyEquivalents,__ATOMIC_RELAXED);
}
+ (void)setUsesUserKeyEquivalents:(BOOL)enabled {
    __atomic_store_n(&usesUserKeyEquivalents,!!enabled,__ATOMIC_RELAXED);
}
+ (void)mineUserKeyEquivalentsChanged:(NSNotification *)notification {
    @synchronized(NSMenuItem.class) {
        [userKeyEquivalents release];userKeyEquivalents=nil;
    }
}
- (NSString *)userKeyEquivalent { return userKey(self,NULL) ?: @""; }
- (NSString *)keyEquivalent {
    return [[self class] usesUserKeyEquivalents] ? (userKey(self,NULL) ?: _key) : _key;
}
- (NSEventModifierFlags)keyEquivalentModifierMask {
    NSEventModifierFlags flags;
    if ([[self class] usesUserKeyEquivalents] && userKey(self,&flags)) return flags;
    return _mask;
}
- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeObject:self.title forKey:@"NSTitle"];
    [coder encodeObject:self.identifier forKey:@"NSUserInterfaceItemIdentifier"];
    [coder encodeObject:_key forKey:@"NSKeyEquiv"];
    [coder encodeObject:self.action ? NSStringFromSelector(self.action) : nil forKey:@"NSAction"];
    [coder encodeConditionalObject:self.target forKey:@"NSTarget"];
    [coder encodeObject:self.submenu forKey:@"NSSubmenu"];
    [coder encodeInteger:self.tag forKey:@"NSTag"];
    [coder encodeInteger:self.state forKey:@"NSState"];
    [coder encodeInteger:_mask forKey:@"NSKeyEquivModMask"];
    [coder encodeInteger:self.indentationLevel forKey:@"NSIndent"];
    [coder encodeBool:self.separatorItem forKey:@"NSIsSeparator"];
    [coder encodeBool:!self.enabled forKey:@"NSIsDisabled"];
    [coder encodeBool:self.hidden forKey:@"NSIsHidden"];
    [coder encodeBool:self.alternate forKey:@"NSIsAlternate"];
    [coder encodeBool:self.allowsKeyEquivalentWhenHidden forKey:@"NSAllowsKeyEquivalentWhenHidden"];
    [coder encodeObject:self.toolTip forKey:@"NSToolTip"];
    [coder encodeObject:self.representedObject forKey:@"NSRepresentedObject"];
    [coder encodeObject:self.image forKey:@"NSImage"];
    [coder encodeObject:self.view forKey:@"NSView"];
}
@synthesize title = _title, action = _action, keyEquivalent = _key,
            keyEquivalentModifierMask = _mask, tag = _tag, state = _state,
            indentationLevel = _indent, enabled = _enabled, hidden = _hidden,
            alternate = _alternate, allowsKeyEquivalentWhenHidden = _hiddenKeys,
            representedObject = _represented, image = _image, view = _view, toolTip = _toolTip;
@synthesize identifier = _identifier;
- (instancetype)init {
    return [self initWithTitle:@"" action:NULL keyEquivalent:@""];
}
- (instancetype)initWithTitle:(NSString *)title action:(SEL)action keyEquivalent:(NSString *)key {
    if ((self = [super init])) {
        _title = [(title ?: @"") copy];
        _key = [(key ?: @"") copy];
        _action = action;
        _enabled = YES;
        _mask = NSEventModifierFlagCommand;
    }
    return self;
}
+ (NSMenuItem *)separatorItem {
    NSMenuItem *item = [[[self alloc] init] autorelease];
    item->_separator = YES;
    item.enabled = NO;
    return item;
}
- (BOOL)isSeparatorItem {
    return _separator;
}
- (NSMenu *)menu {
    return _parent;
}
- (BOOL)hasSubmenu {
    return self.submenu != nil;
}
- (NSMenuItem *)parentItem {
    return _parent ? _parent->_owner : nil;
}
@synthesize submenu = _submenu;
- (id)target {
    return _target;
}
- (void)setTarget:(id)target {
    _target = target;
}
#define MINE_MENU_ITEM_SETTER(type,selector,field) \
    - (void)selector:(type)value { \
        if (field==value) return; \
        field=value; [_parent itemChanged:self]; \
    }
MINE_MENU_ITEM_SETTER(BOOL,setEnabled,_enabled)
MINE_MENU_ITEM_SETTER(BOOL,setHidden,_hidden)
MINE_MENU_ITEM_SETTER(BOOL,setAlternate,_alternate)
MINE_MENU_ITEM_SETTER(NSInteger,setState,_state)
MINE_MENU_ITEM_SETTER(NSInteger,setIndentationLevel,_indent)
MINE_MENU_ITEM_SETTER(NSEventModifierFlags,setKeyEquivalentModifierMask,_mask)
#undef MINE_MENU_ITEM_SETTER
- (void)setTitle:(NSString *)title {
    NSString *value=title ?: @"";
    if ([_title isEqual:value]) return;
    value=[value copy];[_title release];_title=value;[_parent itemChanged:self];
}
- (void)setKeyEquivalent:(NSString *)key {
    NSString *value=key ?: @"";
    if ([_key isEqual:value]) return;
    value=[value copy];[_key release];_key=value;[_parent itemChanged:self];
}
- (void)setImage:(id)image {
    if (_image==image) return;
    [image retain];[_image release];_image=image;[_parent itemChanged:self];
}
- (void)setView:(id)view {
    if (_view==view) return;
    [view retain];[_view release];_view=view;[_parent itemChanged:self];
}
- (NSMenu *)submenu {
    return _submenu;
}
- (void)setSubmenu:(NSMenu *)menu {
    if (menu == _submenu)
        return;
    if (menu && menu->_owner && menu->_owner != self) {
        // A menu whose owning item is no longer in any menu has no supermenu,
        // so AppKit permits attaching it to another item. Such apps rebuild
        // their menu bar with items they detached from the previous menu.
        NSMenuItem *previous = menu->_owner;
        if (previous.menu) {
            if (getenv("MINE_TRACE_WINDOW"))
                fprintf(stderr, "mine: submenu conflict menu=%s owner-item=%s owner-menu=%s new-item=%s new-item-menu=%s\n",
                        menu.title.UTF8String ?: "", previous.title.UTF8String ?: "",
                        previous.menu.title.UTF8String ?: "", _title.UTF8String ?: "",
                        _parent.title.UTF8String ?: "(detached)");
            mineRaise(NSInvalidArgumentException, @"Submenu already belongs to an item");
        }
        // The previous item is detached from every menu; drop its ownership.
        menu->_owner = nil;
        previous->_submenu = nil;
        [menu release];
    }
    for (NSMenu *p = _parent; p; p = p.supermenu)
        if (p == menu && menu)
            mineRaise(NSInvalidArgumentException, @"Recursive submenu");
    if (_submenu)
        _submenu->_owner = nil;
    [menu retain];
    [_submenu release];
    _submenu = menu;
    if (menu)
        menu->_owner = self;
    [_parent itemChanged:self];
}
- (id)copyWithZone:(NSZone *)zone {
    NSMenuItem *copy = [[[self class] alloc] initWithTitle:_title
                                                    action:_action
                                             keyEquivalent:_key];
    copy.target = self.target;
    copy.identifier = self.identifier;
    copy.keyEquivalentModifierMask = _mask;
    copy.tag = _tag;
    copy.state = _state;
    copy.enabled = _enabled;
    copy.hidden = _hidden;
    copy.alternate = _alternate;
    copy.indentationLevel = _indent;
    copy.toolTip = _toolTip;
    copy.representedObject = _represented;
    copy.image = _image;
    copy->_separator = _separator;
    copy.allowsKeyEquivalentWhenHidden = _hiddenKeys;
    if (_submenu)
        copy.submenu = [[_submenu copy] autorelease];
    return copy;
}
- (void)dealloc {
    if (_submenu)
        _submenu->_owner = nil;
    [_submenu release];
    [_title release];
    [_key release];
    [_toolTip release];
    [_identifier release];
    [_represented release];
    [_image release];
    [_view release];
    [super dealloc];
}
@end
@implementation NSMenu
@synthesize title = _title, autoenablesItems = _autoenables, minimumWidth = _width, showsStateColumn = _showsStateColumn;
@synthesize identifier = _identifier;
- (void)setShowsStateColumn:(BOOL)shown {
    shown=!!shown;
    if (_showsStateColumn==shown) return;
    _showsStateColumn=shown;
    mineMenuAppearanceChanged(self);
}
- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeObject:_title forKey:@"NSTitle"];
    [coder encodeObject:_identifier forKey:@"NSMenuIdentifier"];
    [coder encodeObject:_items forKey:@"NSMenuItems"];
    [coder encodeObject:_font forKey:@"NSFont"];
    [coder encodeBool:!_autoenables forKey:@"NSNoAutoenable"];
    [coder encodeBool:_showsStateColumn forKey:@"NSShowsStateColumn"];
    [coder encodeDouble:_width forKey:@"NSMinimumWidth"];
}
- (id<NSMenuDelegate>)delegate { return _delegate; }
- (void)setDelegate:(id<NSMenuDelegate>)delegate { _delegate = delegate; }
- (instancetype)init {
    return [self initWithTitle:@""];
}
- (instancetype)initWithTitle:(NSString *)title {
    if ((self = [super init])) {
        _title = [(title ?: @"") copy];
        _items = [NSMutableArray new];
        _autoenables = YES;
        _showsStateColumn = YES;
    }
    return self;
}
- (NSMenu *)supermenu {
    return _owner.menu;
}
- (NSInteger)numberOfItems {
    return (NSInteger)_items.count;
}
- (NSArray *)itemArray {
    return [[_items copy] autorelease];
}
- (void)mineValidateItem:(NSMenuItem *)item {
    if (!item || (item.menu && item.menu != self))
        mineRaise(NSInvalidArgumentException, @"Menu item already has an owner");
    for (NSMenu *p = self; p; p = p.supermenu)
        if (item.submenu == p)
            mineRaise(NSInvalidArgumentException, @"Recursive submenu");
}
- (void)setItemArray:(NSArray *)items {
    NSArray *order = [[items copy] autorelease];
    for (NSUInteger i = 0; i < order.count; i++) {
        [self mineValidateItem:order[i]];
        if ([order indexOfObjectIdenticalTo:order[i]] != i)
            mineRaise(NSInvalidArgumentException, @"Duplicate menu item");
    }
    [self removeAllItems];
    for (NSMenuItem *item in order)
        [self addItem:item];
}
- (void)addItem:(NSMenuItem *)item {
    [self insertItem:item atIndex:self.numberOfItems];
}
- (NSMenuItem *)addItemWithTitle:(NSString *)title
                          action:(SEL)action
                   keyEquivalent:(NSString *)key {
    return [self insertItemWithTitle:title
                              action:action
                       keyEquivalent:key
                             atIndex:self.numberOfItems];
}
- (void)insertItem:(NSMenuItem *)item atIndex:(NSInteger)i {
    [self mineValidateItem:item];
    if (item.menu)
        mineRaise(NSInvalidArgumentException, @"Item is already in this menu");
    if (!_items) _items = [NSMutableArray new];
    [_items insertObject:item atIndex:i];
    item->_parent = self;
    postItemChange(self,NSMenuDidAddItemNotification,i);
}
- (NSMenuItem *)insertItemWithTitle:(NSString *)title
                             action:(SEL)action
                      keyEquivalent:(NSString *)key
                            atIndex:(NSInteger)i {
    NSMenuItem *item = [[[NSMenuItem alloc] initWithTitle:title action:action
                                            keyEquivalent:key] autorelease];
    [self insertItem:item atIndex:i];
    return item;
}
- (void)removeItemAtIndex:(NSInteger)i {
    NSMenuItem *item = [self itemAtIndex:i];
    if (!item)
        mineRaise(NSRangeException, @"Menu item index is out of range");
    item->_parent = nil;
    [_items removeObjectAtIndex:i];
    postItemChange(self,NSMenuDidRemoveItemNotification,i);
}
- (void)removeItem:(NSMenuItem *)item {
    NSInteger i = [self indexOfItem:item];
    if (i >= 0)
        [self removeItemAtIndex:i];
}
- (void)removeAllItems {
    for (NSMenuItem *item in [self.itemArray reverseObjectEnumerator]) [self removeItem:item];
}
- (void)itemChanged:(NSMenuItem *)item {
    NSInteger index=[self indexOfItem:item];
    if (index>=0) postItemChange(self,NSMenuDidChangeItemNotification,index);
}
- (NSMenuItem *)itemAtIndex:(NSInteger)i {
    return _items[(NSUInteger)i];
}
- (NSInteger)indexOfItem:(NSMenuItem *)item {
    if (!_items || !item) return -1;
    NSUInteger i = [_items indexOfObjectIdenticalTo:item];
    return i == NSNotFound ? -1 : (NSInteger)i;
}
- (NSInteger)indexOfItemWithTitle:(NSString *)title {
    for (NSUInteger i = 0; i < _items.count; i++)
        if ([[(NSMenuItem *)_items[i] title] isEqual:title])
            return (NSInteger)i;
    return -1;
}
- (NSInteger)indexOfItemWithTag:(NSInteger)tag {
    for (NSUInteger i = 0; i < _items.count; i++)
        if ([(NSMenuItem *)_items[i] tag] == tag)
            return (NSInteger)i;
    return -1;
}
- (NSInteger)indexOfItemWithSubmenu:(NSMenu *)menu {
    for (NSUInteger i = 0; i < _items.count; i++)
        if ([(NSMenuItem *)_items[i] submenu] == menu)
            return (NSInteger)i;
    return -1;
}
- (NSInteger)indexOfItemWithTarget:(id)target andAction:(SEL)action {
    for (NSUInteger i=0;i<_items.count;i++) {
        NSMenuItem *item=_items[i];
        if (item.target==target && (!action || item.action==action)) return (NSInteger)i;
    }
    return -1;
}
- (NSMenuItem *)itemWithTitle:(NSString *)title {
    NSInteger i = [self indexOfItemWithTitle:title];
    return i < 0 ? nil : _items[i];
}
- (NSMenuItem *)itemWithTag:(NSInteger)tag {
    NSInteger i = [self indexOfItemWithTag:tag];
    return i < 0 ? nil : _items[i];
}
- (void)setSubmenu:(NSMenu *)menu forItem:(NSMenuItem *)item {
    if (item.menu != self)
        mineRaise(NSInvalidArgumentException, @"Item is not in this menu");
    item.submenu = menu;
}
- (void)update {
    for (NSMenuItem *item in self.itemArray) {
        if (item.submenu) {
            [item.submenu update];
            continue;
        }
        if (!_autoenables || item.separatorItem)
            continue;
        [self mineUpdateEnabledForItem:item];
    }
}
- (void)minePrepareForTracking {
    id<NSMenuDelegate> delegate = self.delegate;
    if ([delegate respondsToSelector:@selector(menuNeedsUpdate:)]) {
        [delegate menuNeedsUpdate:self];
    } else if ([delegate respondsToSelector:@selector(numberOfItemsInMenu:)]) {
        NSInteger count = [delegate numberOfItemsInMenu:self];
        if (count < 0)
            return;
        while (self.numberOfItems > count)
            [self removeItemAtIndex:self.numberOfItems - 1];
        while (self.numberOfItems < count)
            [self addItemWithTitle:@"" action:NULL keyEquivalent:@""];
        if ([delegate respondsToSelector:@selector(menu:updateItem:atIndex:shouldCancel:)]) {
            NSInteger index = 0;
            for (NSMenuItem *item in self.itemArray)
                if (![delegate menu:self updateItem:item atIndex:index++ shouldCancel:NO])
                    break;
        }
    }
}
- (void)mineWillOpen {
    id<NSMenuDelegate> delegate = self.delegate;
    if ([delegate respondsToSelector:@selector(menuWillOpen:)])
        [delegate menuWillOpen:self];
}
- (void)mineDidClose {
    id<NSMenuDelegate> delegate = self.delegate;
    if ([delegate respondsToSelector:@selector(menuDidClose:)])
        [delegate menuDidClose:self];
}
- (void)mineWillHighlightItem:(NSMenuItem *)item {
    id<NSMenuDelegate> delegate = self.delegate;
    if ([delegate respondsToSelector:@selector(menu:willHighlightItem:)])
        [delegate menu:self willHighlightItem:item];
}
- (void)mineUpdateEnabledForItem:(NSMenuItem *)item {
    id target = [NSApplication.sharedApplication targetForAction:item.action
                                                              to:item.target
                                                            from:item];
    BOOL enabled = target != nil;
    if (enabled && [target respondsToSelector:@selector(validateMenuItem:)])
        enabled = [target validateMenuItem:item];
    item.enabled = enabled;
}
- (void)performActionForItemAtIndex:(NSInteger)i {
    NSMenuItem *item = [self itemAtIndex:i];
    if (item.enabled && !item.separatorItem)
        [NSApplication.sharedApplication sendAction:item.action to:item.target from:item];
}
- (BOOL)popUpMenuPositioningItem:(NSMenuItem *)item atLocation:(NSPoint)location inView:(NSView *)view {
    return mineMenuPopUp(self,item,location,view);
}
- (BOOL)performKeyEquivalent:(NSEvent *)event {
    if (event.type != NSEventTypeKeyDown)
        return NO;
    NSString *key = event.charactersIgnoringModifiers;
    NSUInteger flags = event.modifierFlags;
    const NSUInteger relevant = NSEventModifierFlagShift | NSEventModifierFlagControl |
                                NSEventModifierFlagOption | NSEventModifierFlagCommand;
    for (NSMenuItem *item in self.itemArray) {
        if (item.hidden && !item.allowsKeyEquivalentWhenHidden)
            continue;
        if (item.submenu && [item.submenu performKeyEquivalent:event])
            return YES;
        if (!item.enabled)
            continue;
        NSString *equivalent=item.keyEquivalent;
        if (!equivalent.length || [equivalent caseInsensitiveCompare:key] != NSOrderedSame)
            continue;
        NSUInteger wanted = item.keyEquivalentModifierMask & relevant;
        if (![equivalent isEqual:equivalent.lowercaseString])
            wanted |= NSEventModifierFlagShift;
        if ((flags & relevant) == wanted && [NSApplication.sharedApplication sendAction:item.action
                                                                                     to:item.target
                                                                                   from:item])
            return YES;
    }
    return NO;
}
- (id)copyWithZone:(NSZone *)zone {
    NSMenu *copy = [[[self class] alloc] initWithTitle:self.title];
    copy.font=self.font;
    copy.identifier=self.identifier;
    copy.autoenablesItems = _autoenables;
    copy.showsStateColumn = _showsStateColumn;
    copy.minimumWidth = _width;
    copy.delegate = self.delegate;
    for (NSMenuItem *item in _items)
        [copy addItem:[[item copy] autorelease]];
    return copy;
}
- (void)dealloc {
    for (NSMenuItem *item in _items)
        item->_parent = nil;
    [_font release];
    [_items release];
    [_title release];
    [_identifier release];
    [super dealloc];
}
@end
