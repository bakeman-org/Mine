/* SPDX-License-Identifier: MIT -- owned item graph, typed controls and optional popovers.
 * No physical Touch Bar device is currently exposed by the Native input backend.
 * Item lookup/ownership/coding work without inventing hardware eligibility.
 */
#import <AppKit/AppKit.h>
#import <AppKit/NSTouchBar.h>
#import <AppKit/NSPopover.h>
#import <objc/runtime.h>
#import <Block.h>
#include <sys/param.h>
#include <math.h>
static void badIdentifier(void){@throw[NSException exceptionWithName:NSInvalidArgumentException reason:@"A Touch Bar item needs a nonempty identifier" userInfo:nil];}
NSString *const NSTouchBarItemIdentifierFixedSpaceSmall = @"NSTouchBarItemIdentifierFixedSpaceSmall";
NSString *const NSTouchBarItemIdentifierFixedSpaceLarge = @"NSTouchBarItemIdentifierFixedSpaceLarge";
const NSSliderAccessoryWidth NSSliderAccessoryWidthDefault = 0;
const NSSliderAccessoryWidth NSSliderAccessoryWidthWide = -1;

@interface MineTouchBarSpacer : NSTouchBarItem
@end
@implementation MineTouchBarSpacer {
    NSView *_spacer;
}
- (NSView *)view {
    if (!_spacer) {
        CGFloat width = [self.identifier isEqual:NSTouchBarItemIdentifierFixedSpaceSmall] ? 8 :
                        [self.identifier isEqual:NSTouchBarItemIdentifierFixedSpaceLarge] ? 16 : 0;
        _spacer = [[NSView alloc] initWithFrame:NSMakeRect(0,0,width,1)];
    }
    return _spacer;
}
- (void)dealloc { [_spacer release]; [super dealloc]; }
@end
@implementation NSTouchBarItem {
    NSString *_identifier;
}
@synthesize identifier=_identifier;
- (instancetype)initWithIdentifier:(NSString *)identifier {
    if(![identifier isKindOfClass:NSString.class]||!identifier.length){[self release];badIdentifier();}
    if((self=[super init]))_identifier=[identifier copy];return self;
}
- (instancetype)init { [self release];badIdentifier();return nil; }
- (NSView *)view{return nil;}
- (NSViewController *)viewController{return nil;}
- (BOOL)isVisible{return NO;}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if((self=[self initWithIdentifier:[coder decodeObjectForKey:@"NSIdentifier"]])){
        self.customizationLabel=[coder decodeObjectForKey:@"NSCustomizationLabel"];
        self.visibilityPriority=[coder decodeFloatForKey:@"NSVisibilityPriority"];
    }return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeObject:_identifier forKey:@"NSIdentifier"];
    [coder encodeObject:self.customizationLabel forKey:@"NSCustomizationLabel"];
    [coder encodeFloat:self.visibilityPriority forKey:@"NSVisibilityPriority"];
}
- (void)dealloc{[_identifier release];[_customizationLabel release];[super dealloc];}
@end
@implementation NSCustomTouchBarItem {
    NSView *_itemView;NSViewController *_itemController;
}
- (NSView *)view{return _itemController?_itemController.view:_itemView;}
- (void)setView:(NSView *)view {
    [view retain];[_itemView release];_itemView=view;[_itemController release];_itemController=nil;
}
- (NSViewController *)viewController{return _itemController;}
- (void)setViewController:(NSViewController *)controller {
    [controller retain];[_itemController release];_itemController=controller;[_itemView release];_itemView=nil;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if((self=[super initWithCoder:coder])){NSViewController *controller=[coder decodeObjectForKey:@"NSViewController"];
        if(controller)self.viewController=controller;else self.view=[coder decodeObjectForKey:@"NSView"];}
    return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
    [super encodeWithCoder:coder];[coder encodeObject:_itemController forKey:@"NSViewController"];
    if(!_itemController)[coder encodeObject:_itemView forKey:@"NSView"];
}
- (void)dealloc{[_itemView release];[_itemController release];[super dealloc];}
@end
@implementation NSTouchBar {
    __weak id<NSTouchBarDelegate> _delegate;
    NSSet *_templateItems;NSArray *_defaultItemIdentifiers;
    NSMutableDictionary *_items;
}
@synthesize delegate=_delegate,templateItems=_templateItems,defaultItemIdentifiers=_defaultItemIdentifiers;
- (instancetype)init {
    if((self=[super init])){_items=[NSMutableDictionary new];_templateItems=[NSSet new];_defaultItemIdentifiers=[NSArray new];}
    return self;
}
- (void)setTemplateItems:(NSSet *)items {
    for(id item in items)if(![item isKindOfClass:NSTouchBarItem.class])badIdentifier();
    NSSet *copy=[items copy]?:[NSSet new];[_templateItems release];_templateItems=copy;[_items removeAllObjects];
}
- (void)setDefaultItemIdentifiers:(NSArray *)identifiers {
    for(id identifier in identifiers)if(![identifier isKindOfClass:NSString.class]||![identifier length])badIdentifier();
    NSArray *copy=[identifiers copy]?:[NSArray new];[_defaultItemIdentifiers release];_defaultItemIdentifiers=copy;
}
- (NSTouchBarItem *)itemForIdentifier:(NSString *)identifier {
    if(!identifier)return nil;
    NSTouchBarItem *item=_items[identifier];if(item)return item;
    for(NSTouchBarItem *candidate in _templateItems)if([candidate.identifier isEqual:identifier]){item=candidate;break;}
    if(!item && [self.delegate respondsToSelector:@selector(touchBar:makeItemForIdentifier:)])
        item=[self.delegate touchBar:self makeItemForIdentifier:identifier];
    if(!item && ([identifier isEqual:NSTouchBarItemIdentifierFlexibleSpace] ||
                 [identifier isEqual:NSTouchBarItemIdentifierFixedSpaceSmall] ||
                 [identifier isEqual:NSTouchBarItemIdentifierFixedSpaceLarge]))
        item=[[[MineTouchBarSpacer alloc]initWithIdentifier:identifier]autorelease];
    if(item){if(![item isKindOfClass:NSTouchBarItem.class]||![item.identifier isEqual:identifier])badIdentifier();_items[identifier]=item;}
    return item;
}
- (NSArray *)itemIdentifiers {
    NSMutableArray *identifiers=[NSMutableArray array];
    for(NSString *identifier in _defaultItemIdentifiers)if([self itemForIdentifier:identifier])[identifiers addObject:identifier];
    return [[identifiers copy]autorelease];
}
- (BOOL)isVisible{return NO;}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if((self=[self init])){self.templateItems=[coder decodeObjectForKey:@"NSTemplateItems"];
        self.defaultItemIdentifiers=[coder decodeObjectForKey:@"NSDefaultItemIdentifiers"];
        self.customizationIdentifier=[coder decodeObjectForKey:@"NSCustomizationIdentifier"];
        self.customizationAllowedItemIdentifiers=[coder decodeObjectForKey:@"NSCustomizationAllowedItemIdentifiers"];
        self.customizationRequiredItemIdentifiers=[coder decodeObjectForKey:@"NSCustomizationRequiredItemIdentifiers"];
        self.principalItemIdentifier=[coder decodeObjectForKey:@"NSPrincipalItemIdentifier"];
        self.escapeKeyReplacementItemIdentifier=[coder decodeObjectForKey:@"NSEscapeKeyReplacementItemIdentifier"];}
    return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeObject:_templateItems forKey:@"NSTemplateItems"];[coder encodeObject:_defaultItemIdentifiers forKey:@"NSDefaultItemIdentifiers"];
    [coder encodeObject:self.customizationIdentifier forKey:@"NSCustomizationIdentifier"];
    [coder encodeObject:self.customizationAllowedItemIdentifiers forKey:@"NSCustomizationAllowedItemIdentifiers"];
    [coder encodeObject:self.customizationRequiredItemIdentifiers forKey:@"NSCustomizationRequiredItemIdentifiers"];
    [coder encodeObject:self.principalItemIdentifier forKey:@"NSPrincipalItemIdentifier"];
    [coder encodeObject:self.escapeKeyReplacementItemIdentifier forKey:@"NSEscapeKeyReplacementItemIdentifier"];
}
- (void)dealloc {
    [_templateItems release];[_defaultItemIdentifiers release];[_items release];[_customizationIdentifier release];
    [_customizationAllowedItemIdentifiers release];[_customizationRequiredItemIdentifiers release];
    [_principalItemIdentifier release];[_escapeKeyReplacementItemIdentifier release];[super dealloc];
}
@end
@implementation NSPopoverTouchBarItem {
    NSPopover *_popover;
}
- (NSView *)view{return self.collapsedRepresentationView;}
- (void)showPopover:(id)sender {
    (void)sender;NSView *anchor=self.collapsedRepresentationView;
    // A detached item has no presentation target, just as on hosts without a bar.
    if(!anchor.window||!self.popoverTouchBar)return;
    NSMutableArray *views=[NSMutableArray array];
    for(NSString *identifier in self.popoverTouchBar.itemIdentifiers){NSView *view=[self.popoverTouchBar itemForIdentifier:identifier].view;if(view)[views addObject:view];}
    if(!views.count)return;
    NSStackView *stack=[NSStackView stackViewWithViews:views];stack.spacing=8;
    CGFloat width=16,height=30;for(NSView *view in views){width+=MAX(30,view.frame.size.width)+8;height=MAX(height,view.frame.size.height+16);}
    stack.frame=NSMakeRect(0,0,width,height);
    NSViewController *controller=[[[NSViewController alloc]init]autorelease];controller.view=stack;
    if(!_popover)_popover=[NSPopover new];_popover.contentViewController=controller;_popover.contentSize=stack.frame.size;_popover.behavior=NSPopoverBehaviorTransient;
    [_popover showRelativeToRect:anchor.bounds ofView:anchor preferredEdge:NSMaxYEdge];
}
- (void)dismissPopover:(id)sender{(void)sender;[_popover close];}
- (void)dealloc {
    _popover.animates=NO;[_popover close];[_popover release];[_popoverTouchBar release];[_pressAndHoldTouchBar release];
    [_collapsedRepresentationLabel release];[_collapsedRepresentationImage release];[_collapsedRepresentationView release];[super dealloc];
}
@end
@implementation NSResponder (NSTouchBarProvider)
static char responderBarKey;
- (NSTouchBar *)makeTouchBar{return nil;}
- (NSTouchBar *)touchBar {
    NSTouchBar *bar=objc_getAssociatedObject(self,&responderBarKey);
    if(!bar){bar=[self makeTouchBar];if(bar)self.touchBar=bar;}return bar;
}
- (void)setTouchBar:(NSTouchBar *)bar{objc_setAssociatedObject(self,&responderBarKey,bar,OBJC_ASSOCIATION_RETAIN_NONATOMIC);}
@end

@implementation NSGroupTouchBarItem {
    NSStackView *_stack;
}
+ (instancetype)groupItemWithIdentifier:(NSString *)identifier items:(NSArray *)items {
    return [self groupItemWithIdentifier:identifier items:items allowedCompressionOptions:0];
}
+ (instancetype)groupItemWithIdentifier:(NSString *)identifier items:(NSArray *)items
             allowedCompressionOptions:(NSUserInterfaceCompressionOptions)options {
    NSGroupTouchBarItem *group = [[[self alloc] initWithIdentifier:identifier] autorelease];
    NSMutableArray *identifiers = [NSMutableArray arrayWithCapacity:items.count];
    for (NSTouchBarItem *item in items) {
        if (![item isKindOfClass:NSTouchBarItem.class] || [identifiers containsObject:item.identifier]) badIdentifier();
        [identifiers addObject:item.identifier];
    }
    group.groupTouchBar.templateItems = [NSSet setWithArray:items ?: @[]];
    group.groupTouchBar.defaultItemIdentifiers = identifiers;
    group.prioritizedCompressionOptions = options ? @[@(options)] : @[];
    return group;
}
+ (instancetype)alertStyleGroupItemWithIdentifier:(NSString *)identifier {
    NSGroupTouchBarItem *group = [[[self alloc] initWithIdentifier:identifier] autorelease];
    group.prefersEqualWidths = YES;
    return group;
}
- (instancetype)initWithIdentifier:(NSString *)identifier {
    if ((self = [super initWithIdentifier:identifier])) _groupTouchBar = [NSTouchBar new];
    return self;
}
- (NSView *)view {
    if (!_stack) _stack = [NSStackView new];
    NSMutableArray *views = [NSMutableArray array];
    for (NSString *identifier in self.groupTouchBar.itemIdentifiers) {
        NSTouchBarItem *item = [self.groupTouchBar itemForIdentifier:identifier];
        if (item == self) continue;
        NSView *view = item.view;
        if (view && ![views containsObject:view]) [views addObject:view];
    }
    if (_groupUserInterfaceLayoutDirection == NSUserInterfaceLayoutDirectionRightToLeft)
        views = [NSMutableArray arrayWithArray:views.reverseObjectEnumerator.allObjects];
    if (![_stack.arrangedSubviews isEqual:views]) {
        for (NSView *view in _stack.arrangedSubviews) { [_stack removeArrangedSubview:view]; [view removeFromSuperview]; }
        for (NSView *view in views) [_stack addArrangedSubview:view];
    }
    CGFloat width = 0, height = 0;
    for (NSView *view in views) {
        width += MAX(view.frame.size.width,_preferredItemWidth);
        height = MAX(height,view.frame.size.height);
    }
    _stack.spacing = 6;
    _stack.distribution = _prefersEqualWidths ? NSStackViewDistributionFillEqually : NSStackViewDistributionFill;
    _stack.frame = NSMakeRect(0,0,width+(views.count ? 6*(views.count-1) : 0),height);
    return _stack;
}
- (NSUserInterfaceCompressionOptions)effectiveCompressionOptions { return 0; }
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [super initWithCoder:coder])) {
        NSTouchBar *bar = [coder decodeObjectForKey:@"NSGroupTouchBar"];
        if (bar) self.groupTouchBar = bar;
        self.prefersEqualWidths = [coder decodeBoolForKey:@"NSPrefersEqualWidths"];
        self.preferredItemWidth = [coder decodeDoubleForKey:@"NSPreferredItemWidth"];
        self.groupUserInterfaceLayoutDirection = [coder decodeIntegerForKey:@"NSLayoutDirection"];
        self.prioritizedCompressionOptions = [coder decodeObjectForKey:@"NSCompressionOptions"];
    }
    return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
    [super encodeWithCoder:coder];
    [coder encodeObject:_groupTouchBar forKey:@"NSGroupTouchBar"];
    [coder encodeBool:_prefersEqualWidths forKey:@"NSPrefersEqualWidths"];
    [coder encodeDouble:_preferredItemWidth forKey:@"NSPreferredItemWidth"];
    [coder encodeInteger:_groupUserInterfaceLayoutDirection forKey:@"NSLayoutDirection"];
    [coder encodeObject:_prioritizedCompressionOptions forKey:@"NSCompressionOptions"];
}
- (void)dealloc { [_stack release]; [_groupTouchBar release]; [_prioritizedCompressionOptions release]; [super dealloc]; }
@end

@interface NSSliderAccessory (MineSlider)
- (NSImage *)mineImage;
- (void)mineAttachTo:(NSSliderTouchBarItem *)item minimum:(BOOL)minimum;
- (void)mineChangeValueByStep:(BOOL)step;
@end
typedef enum : NSUInteger { MineSliderAutomatic, MineSliderReset, MineSliderStep, MineSliderTarget, MineSliderBlock } MineSliderBehavior;
@implementation NSSliderAccessoryBehavior {
    MineSliderBehavior _kind;
    __weak id _target;
    SEL _action;
    void (^_handler)(NSSliderAccessory *);
}
+ (instancetype)mineWithKind:(MineSliderBehavior)kind {
    NSSliderAccessoryBehavior *behavior = [[self new] autorelease];
    behavior->_kind = kind;
    return behavior;
}
+ (NSSliderAccessoryBehavior *)automaticBehavior { return [self mineWithKind:MineSliderAutomatic]; }
+ (NSSliderAccessoryBehavior *)valueResetBehavior { return [self mineWithKind:MineSliderReset]; }
+ (NSSliderAccessoryBehavior *)valueStepBehavior { return [self mineWithKind:MineSliderStep]; }
+ (NSSliderAccessoryBehavior *)behaviorWithHandler:(void (^)(NSSliderAccessory *))handler {
    if (!handler) return nil;
    NSSliderAccessoryBehavior *behavior = [self mineWithKind:MineSliderBlock];
    behavior->_handler = Block_copy(handler);
    return behavior;
}
+ (NSSliderAccessoryBehavior *)behaviorWithTarget:(id)target action:(SEL)action {
    if (!action) return nil;
    NSSliderAccessoryBehavior *behavior = [self mineWithKind:MineSliderTarget];
    behavior->_target = target; behavior->_action = action;
    return behavior;
}
- (void)handleAction:(NSSliderAccessory *)sender {
    if (!sender.enabled) return;
    switch (_kind) {
        case MineSliderBlock: if (_handler) _handler(sender); break;
        case MineSliderTarget: [NSApp sendAction:_action to:_target from:sender]; break;
        case MineSliderReset: [sender mineChangeValueByStep:NO]; break;
        case MineSliderStep: case MineSliderAutomatic: [sender mineChangeValueByStep:YES]; break;
    }
}
- (id)copyWithZone:(NSZone *)zone { return [self retain]; }
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [super init])) {
        _kind = [coder decodeIntegerForKey:@"NSKind"];
        if (_kind > MineSliderTarget) { [self release]; return nil; }
        _target = [coder decodeObjectForKey:@"NSTarget"];
        NSString *action = [coder decodeObjectForKey:@"NSAction"];
        if (action.length) _action = NSSelectorFromString(action);
    }
    return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
    if (_kind == MineSliderBlock) @throw [NSException exceptionWithName:NSInvalidArchiveOperationException
        reason:@"A slider accessory block cannot be archived" userInfo:nil];
    [coder encodeInteger:_kind forKey:@"NSKind"];
    [coder encodeConditionalObject:_target forKey:@"NSTarget"];
    if (_action) [coder encodeObject:NSStringFromSelector(_action) forKey:@"NSAction"];
}
- (void)dealloc { if (_handler) Block_release(_handler); [super dealloc]; }
@end

@implementation NSSliderAccessory {
    NSImage *_image;
    __weak NSSliderTouchBarItem *_item;
    BOOL _minimum;
}
+ (instancetype)accessoryWithImage:(NSImage *)image {
    if (![image isKindOfClass:NSImage.class]) return nil;
    NSSliderAccessory *accessory = [[self new] autorelease];
    accessory->_image = [image retain];
    return accessory;
}
- (instancetype)init {
    if ((self = [super init])) {
        _enabled = YES;
        _behavior = [NSSliderAccessoryBehavior.automaticBehavior retain];
    }
    return self;
}
- (NSImage *)mineImage { return _image; }
- (void)mineAttachTo:(NSSliderTouchBarItem *)item minimum:(BOOL)minimum { _item = item; _minimum = minimum; }
- (void)mineChangeValueByStep:(BOOL)step {
    NSSliderTouchBarItem *item = _item;
    NSSlider *slider = item.slider;
    if (!slider || !slider.enabled) return;
    double bound = _minimum ? slider.minValue : slider.maxValue;
    double increment = slider.altIncrementValue;
    if (step && !(increment > 0)) increment = (slider.maxValue-slider.minValue)/10;
    double value = slider.doubleValue;
    if (!step) value = bound;
    else value = _minimum ? fmax(bound,value-increment) : fmin(bound,value+increment);
    slider.doubleValue = value;
    if (item.action) [NSApp sendAction:item.action to:item.target from:item];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [self init])) {
        NSData *data = [coder decodeObjectForKey:@"NSImageData"];
        if (data) _image = [[NSImage alloc] initWithData:data];
        if ([coder containsValueForKey:@"NSEnabled"]) self.enabled = [coder decodeBoolForKey:@"NSEnabled"];
        self.behavior = [coder decodeObjectForKey:@"NSBehavior"] ?: NSSliderAccessoryBehavior.automaticBehavior;
    }
    return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeObject:_image.TIFFRepresentation forKey:@"NSImageData"];
    [coder encodeBool:_enabled forKey:@"NSEnabled"];
    [coder encodeObject:_behavior forKey:@"NSBehavior"];
}
- (void)dealloc { [_image release]; [_behavior release]; [super dealloc]; }
@end

@implementation NSSliderTouchBarItem {
    NSStackView *_stack;
    NSTextField *_text;
    NSButton *_minimumButton, *_maximumButton;
    __weak id _target;
}
- (instancetype)initWithIdentifier:(NSString *)identifier {
    if ((self = [super initWithIdentifier:identifier])) {
        _slider = [[NSSlider alloc] initWithFrame:NSMakeRect(0,0,128,26)];
        _slider.target = self; _slider.action = @selector(mineSliderChanged:);
        _slider.continuous = YES;
        _maximumSliderWidth = INFINITY;
    }
    return self;
}
- (id)target { return _target; }
- (void)setTarget:(id)target { _target = target; }
- (void)mineSliderChanged:(NSSlider *)slider { if (self.action) [NSApp sendAction:self.action to:self.target from:self]; }
- (void)mineAccessoryPressed:(NSButton *)button {
    NSSliderAccessory *accessory = button == _minimumButton ? _minimumValueAccessory : _maximumValueAccessory;
    [accessory.behavior handleAction:accessory];
}
- (void)setSlider:(NSSlider *)slider {
    if (!slider || _slider == slider) return;
    [slider retain];
    if (_slider.target == self) { _slider.target = nil; _slider.action = NULL; }
    [_slider release]; _slider = slider;
    _slider.target = self; _slider.action = @selector(mineSliderChanged:);
    if (_stack) [self view];
}
- (void)setMinimumValueAccessory:(NSSliderAccessory *)accessory {
    [accessory retain]; [_minimumValueAccessory mineAttachTo:nil minimum:YES]; [_minimumValueAccessory release];
    _minimumValueAccessory = accessory; [accessory mineAttachTo:self minimum:YES];
    if (_stack) [self view];
}
- (void)setMaximumValueAccessory:(NSSliderAccessory *)accessory {
    [accessory retain]; [_maximumValueAccessory mineAttachTo:nil minimum:NO]; [_maximumValueAccessory release];
    _maximumValueAccessory = accessory; [accessory mineAttachTo:self minimum:NO];
    if (_stack) [self view];
}
- (double)doubleValue { return _slider.doubleValue; }
- (void)setDoubleValue:(double)value { _slider.doubleValue = value; }
- (NSButton *)mineNewAccessoryButton {
    NSButton *button = [[NSButton alloc] initWithFrame:NSMakeRect(0,0,24,26)];
    button.bordered = NO; button.imagePosition = NSImageOnly;
    button.target = self; button.action = @selector(mineAccessoryPressed:);
    return button;
}
- (NSView *)view {
    if (!_stack) {
        _stack = [NSStackView new]; _stack.spacing = 6; _stack.alignment = NSLayoutAttributeCenterY;
        _text = [[NSTextField labelWithString:@""] retain];
        _minimumButton = [self mineNewAccessoryButton];
        _maximumButton = [self mineNewAccessoryButton];
    }
    CGFloat buttonWidth = _valueAccessoryWidth > 0 ? _valueAccessoryWidth : (_valueAccessoryWidth == NSSliderAccessoryWidthWide ? 36 : 24);
    _minimumButton.frame = _maximumButton.frame = NSMakeRect(0,0,buttonWidth,26);
    _minimumButton.image = [_minimumValueAccessory mineImage]; _minimumButton.enabled = _minimumValueAccessory.enabled;
    _maximumButton.image = [_maximumValueAccessory mineImage]; _maximumButton.enabled = _maximumValueAccessory.enabled;
    _text.stringValue = _label ?: @""; [_text sizeToFit];
    CGFloat width = fmax(1,fmax(_minimumSliderWidth,fmin(128,_maximumSliderWidth)));
    _slider.frame = NSMakeRect(0,0,width,26);
    NSMutableArray *views = [NSMutableArray array];
    if (_label.length) [views addObject:_text];
    if (_minimumValueAccessory) [views addObject:_minimumButton];
    [views addObject:_slider];
    if (_maximumValueAccessory) [views addObject:_maximumButton];
    if (![_stack.arrangedSubviews isEqual:views]) {
        for (NSView *view in _stack.arrangedSubviews) { [_stack removeArrangedSubview:view]; [view removeFromSuperview]; }
        for (NSView *view in views) [_stack addArrangedSubview:view];
    }
    CGFloat total = (views.count-1)*_stack.spacing;
    for (NSView *view in views) total += view.frame.size.width;
    _stack.frame = NSMakeRect(0,0,total,26);
    return _stack;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [super initWithCoder:coder])) {
        self.slider = [coder decodeObjectForKey:@"NSSlider"];
        if ([coder containsValueForKey:@"NSMinimum"]) _slider.minValue = [coder decodeDoubleForKey:@"NSMinimum"];
        if ([coder containsValueForKey:@"NSMaximum"]) _slider.maxValue = [coder decodeDoubleForKey:@"NSMaximum"];
        if ([coder containsValueForKey:@"NSDoubleValue"]) _slider.doubleValue = [coder decodeDoubleForKey:@"NSDoubleValue"];
        self.label = [coder decodeObjectForKey:@"NSLabel"];
        self.minimumValueAccessory = [coder decodeObjectForKey:@"NSMinimumValueAccessory"];
        self.maximumValueAccessory = [coder decodeObjectForKey:@"NSMaximumValueAccessory"];
        self.valueAccessoryWidth = [coder decodeDoubleForKey:@"NSValueAccessoryWidth"];
        self.minimumSliderWidth = [coder decodeDoubleForKey:@"NSMinimumSliderWidth"];
        if ([coder containsValueForKey:@"NSMaximumSliderWidth"]) self.maximumSliderWidth = [coder decodeDoubleForKey:@"NSMaximumSliderWidth"];
    }
    return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
    [super encodeWithCoder:coder];
    [coder encodeObject:_label forKey:@"NSLabel"];
    [coder encodeObject:_minimumValueAccessory forKey:@"NSMinimumValueAccessory"];
    [coder encodeObject:_maximumValueAccessory forKey:@"NSMaximumValueAccessory"];
    [coder encodeDouble:_slider.minValue forKey:@"NSMinimum"];
    [coder encodeDouble:_slider.maxValue forKey:@"NSMaximum"];
    [coder encodeDouble:_slider.doubleValue forKey:@"NSDoubleValue"];
    [coder encodeDouble:_valueAccessoryWidth forKey:@"NSValueAccessoryWidth"];
    [coder encodeDouble:_minimumSliderWidth forKey:@"NSMinimumSliderWidth"];
    if (isfinite(_maximumSliderWidth)) [coder encodeDouble:_maximumSliderWidth forKey:@"NSMaximumSliderWidth"];
}
- (void)dealloc {
    if (_slider.target == self) { _slider.target = nil; _slider.action = NULL; }
    [_slider release]; [_label release]; [_minimumValueAccessory release]; [_maximumValueAccessory release];
    [_stack release]; [_text release]; [_minimumButton release]; [_maximumButton release];
    [super dealloc];
}
@end

#import <AppKit/NSSegmentedControl.h>
@implementation NSCandidateListTouchBarItem {
    NSArray *_candidates;
    NSSegmentedControl *_choices;
}
- (instancetype)initWithIdentifier:(NSString *)identifier {
    if((self=[super initWithIdentifier:identifier])){
        _choices=[[NSSegmentedControl alloc] initWithFrame:NSMakeRect(0,0,256,26)];
        _choices.trackingMode=NSSegmentSwitchTrackingMomentary;_choices.target=self;_choices.action=@selector(mineSelect:);
        _candidates=[@[] retain];_allowsCollapsing=YES;_allowsTextInputContextCandidates=YES;
    }
    return self;
}
- (NSView *)view { return _choices; }
- (NSArray *)candidates { return _candidates; }
- (void)setCandidates:(NSArray *)values forSelectedRange:(NSRange)range inString:(NSString *)string {
    NSArray *snapshot=[values copy];[_candidates release];_candidates=snapshot;
    _choices.segmentCount=values.count;
    for(NSUInteger i=0;i<values.count;i++){
        id value=values[i];NSString *label=nil;
        if(_attributedStringForCandidate)label=[_attributedStringForCandidate(value,i) string];
        else if([value isKindOfClass:NSString.class])label=value;
        else if([value isKindOfClass:NSAttributedString.class])label=[value string];
        else if([value respondsToSelector:@selector(replacementString)])label=[value replacementString];
        if(!label && string && range.location<=string.length && range.length<=string.length-range.location)
            label=[string substringWithRange:range];
        [_choices setLabel:label ?: @"" forSegment:i];
    }
}
- (void)mineSelect:(NSSegmentedControl *)sender {
    NSInteger index=sender.selectedSegment;
    if(index<0 || (NSUInteger)index>=_candidates.count)return;
    id<NSCandidateListTouchBarItemDelegate> d=self.delegate;
    if([d respondsToSelector:@selector(candidateListTouchBarItem:shouldSelectCandidateAtIndex:)] &&
       ![d candidateListTouchBarItem:self shouldSelectCandidateAtIndex:index])return;
    if([d respondsToSelector:@selector(candidateListTouchBarItem:beginSelectingCandidateAtIndex:)])
        [d candidateListTouchBarItem:self beginSelectingCandidateAtIndex:index];
    if([d respondsToSelector:@selector(candidateListTouchBarItem:endSelectingCandidateAtIndex:)])
        [d candidateListTouchBarItem:self endSelectingCandidateAtIndex:index];
}
- (void)setCollapsed:(BOOL)collapsed { _collapsed=collapsed;_choices.hidden=collapsed; }
- (void)dealloc { [_attributedStringForCandidate release];[_choices release];[_candidates release];[super dealloc]; }
@end
