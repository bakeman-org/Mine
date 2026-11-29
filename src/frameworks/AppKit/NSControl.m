/* SPDX-License-Identifier: MIT */
#import "../Foundation/FoundationPrivate.h"
#import "AppKitPrivate.h"
#import <objc/runtime.h>
#include <math.h>

@implementation NSCell {
  @protected
    /* Darwin x86_64 exposes this packed word to prebuilt NSCell subclasses.
       Keep continuous in bit 23 and store the conventional cell state bits. */
    uint64_t _cFlags;
  @private
    id _value;
    id _representedObject;
    __weak NSView *_control;
    NSFont *_cellFont;
    NSControlSize _cellControlSize;
    BOOL _cellBordered;
    NSUserInterfaceLayoutDirection _layoutDirection;
    BOOL _explicitLayoutDirection;
    NSEventMask _sendActionMask;
    BOOL _hasExplicitActionMask;
    BOOL _sendsActionOnEndEditing;
}
@synthesize representedObject = _representedObject;
- (NSFont *)font {
    if(!_cellFont)_cellFont=[[NSFont systemFontOfSize:0] retain];
    return _cellFont;
}
- (void)setAlignment:(NSTextAlignment)alignment {
    if (_alignment == alignment) return;
    _alignment=alignment;
    [_control setNeedsDisplay:YES];
}
- (void)setFont:(NSFont *)font {
    // Fonts are immutable and shared by the font provider. Reapplying the
    // same font must not invalidate the entire control's layout each tick.
    if (_cellFont == font) return;
    [font retain];[_cellFont release];_cellFont=font;[_control setNeedsDisplay:YES];
    [_control invalidateIntrinsicContentSize];
}
- (NSControlSize)controlSize { return _cellControlSize; }
- (void)setControlSize:(NSControlSize)size {
    if (_cellControlSize==size)return;
    _cellControlSize=size;
    [_control setNeedsDisplay:YES];[_control invalidateIntrinsicContentSize];
}
- (NSUserInterfaceLayoutDirection)userInterfaceLayoutDirection {
    return _explicitLayoutDirection ? _layoutDirection :
        (_control ? _control.userInterfaceLayoutDirection : NSApplication.sharedApplication.userInterfaceLayoutDirection);
}
- (void)setUserInterfaceLayoutDirection:(NSUserInterfaceLayoutDirection)direction {
    if(direction!=NSUserInterfaceLayoutDirectionLeftToRight && direction!=NSUserInterfaceLayoutDirectionRightToLeft)
        mineRaise(NSInvalidArgumentException,@"Invalid cell user interface layout direction");
    _layoutDirection=direction;_explicitLayoutDirection=YES;[_control setNeedsDisplay:YES];
}
enum { MineCellContinuous = 1u<<23, MineCellDisabled = 1u<<29, MineCellEditable = 1u<<28,
       MineCellHighlighted = 1u<<30, MineCellBezeled = 1u<<22 };
@synthesize tag = _tag, image = _image;
- (BOOL)isEnabled { return !(_cFlags & MineCellDisabled); }
- (void)setEnabled:(BOOL)value { if (value) _cFlags &= ~((uint64_t)MineCellDisabled); else _cFlags |= MineCellDisabled; }
- (BOOL)isEditable { return (_cFlags & MineCellEditable) != 0; }
- (void)setEditable:(BOOL)value { if (value) _cFlags |= MineCellEditable; else _cFlags &= ~((uint64_t)MineCellEditable); }
- (BOOL)isHighlighted { return (_cFlags & MineCellHighlighted) != 0; }
- (void)setHighlighted:(BOOL)value { if (value) _cFlags |= MineCellHighlighted; else _cFlags &= ~((uint64_t)MineCellHighlighted); }
- (BOOL)isBezeled { return (_cFlags & MineCellBezeled) != 0; }
- (BOOL)isBordered { return _cellBordered; }
- (void)setBordered:(BOOL)value { _cellBordered=value; [_control setNeedsDisplay:YES]; }
- (void)setBezeled:(BOOL)value { if (value) _cFlags |= MineCellBezeled; else _cFlags &= ~((uint64_t)MineCellBezeled); }
- (BOOL)isContinuous { return (_cFlags & MineCellContinuous) != 0; }
- (BOOL)sendsActionOnEndEditing { return _sendsActionOnEndEditing; }
- (void)setSendsActionOnEndEditing:(BOOL)value { _sendsActionOnEndEditing=value; }
- (NSEventMask)mineContinuousActionMask { return NSEventMaskFromType(NSEventTypePeriodic); }
- (NSEventMask)mineActionMask {
    NSEventMask flag=[self mineContinuousActionMask];
    return self.continuous ? (_sendActionMask|flag) : (_sendActionMask&~flag);
}
- (BOOL)mineHasExplicitActionMask { return _hasExplicitActionMask; }
- (BOOL)mineSendsActionOnType:(NSEventType)type {
    return self.enabled && type<64 && ([self mineActionMask]&NSEventMaskFromType(type))!=0;
}
- (NSInteger)sendActionOn:(NSEventMask)mask {
    NSEventMask previous=[self mineActionMask];
    const NSEventMask supported=NSEventMaskFromType(NSEventTypeLeftMouseDown)|
        NSEventMaskFromType(NSEventTypeLeftMouseUp)|NSEventMaskFromType(NSEventTypeLeftMouseDragged)|
        NSEventMaskFromType(NSEventTypePeriodic);
    _sendActionMask=mask&supported;
    _hasExplicitActionMask=YES;
    if (_sendActionMask&[self mineContinuousActionMask]) _cFlags|=MineCellContinuous;
    else _cFlags&=~((uint64_t)MineCellContinuous);
    return (NSInteger)previous;
}
- (void)setContinuous:(BOOL)value {
    if (value) _cFlags |= MineCellContinuous;
    else _cFlags &= ~((uint64_t)MineCellContinuous);
}
- (instancetype)init {
    if ((self = [super init])) {
        _value = [@"" retain];
        _sendActionMask=NSEventMaskFromType(NSEventTypeLeftMouseUp);
    }
    return self;
}
- (instancetype)initTextCell:(NSString *)text {
    if ((self = [self init]))
        self.stringValue = text;
    return self;
}
- (instancetype)initImageCell:(id)image {
    if ((self = [self init]))
        self.image = image;
    return self;
}
- (NSView *)controlView {
    return _control;
}
- (void)setControlView:(NSView *)view {
    _control = view;
}
- (id)objectValue {
    // Clients may save a value, clear the cell to refresh its formatter, then
    // restore the saved value in the same autorelease scope. Keep that returned
    // value alive independently of the cell's next mutation.
    return [[_value retain] autorelease];
}
- (BOOL)mineObjectValueAffectsIntrinsicContentSizeFrom:(id)previousValue {
    return YES;
}
- (void)setObjectValue:(id)value {
    id next = [value copy];
    BOOL changed = !(_value == next || [_value isEqual:next]);
    id old = _value;
    _value = next;
    @try {
        NSView *view = _control;
        [view setNeedsDisplay:YES];
        if (changed && view && [self mineObjectValueAffectsIntrinsicContentSizeFrom:old])
            [view invalidateIntrinsicContentSize];
    } @finally {
        [old release];
    }
}
- (NSString *)stringValue {
    if (_formatter && _value) {
        NSString *display=[_formatter stringForObjectValue:_value];
        if (display) return display;
    }
    return [_value isKindOfClass:[NSString class]] ? _value : ([_value description] ?: @"");
}
- (void)setStringValue:(NSString *)s {
    self.objectValue = [[(s ?: @"") copy] autorelease];
}
- (NSString *)title { return self.stringValue; }
- (void)setTitle:(NSString *)title { self.stringValue=title; }
- (NSInteger)integerValue {
    return [_value integerValue];
}
- (void)setIntegerValue:(NSInteger)n {
    self.objectValue = @(n);
}
- (double)doubleValue {
    return [_value doubleValue];
}
- (void)setDoubleValue:(double)n {
    self.objectValue = @(n);
}
- (float)floatValue {
    return [_value floatValue];
}
- (void)setFloatValue:(float)n {
    self.objectValue = @(n);
}
- (int)intValue {
    return [_value intValue];
}
- (void)setIntValue:(int)n {
    self.objectValue = @(n);
}
- (void)takeDoubleValueFrom:(id)sender { self.doubleValue=[sender doubleValue]; }
- (void)takeFloatValueFrom:(id)sender { self.floatValue=[sender floatValue]; }
- (void)takeIntValueFrom:(id)sender { self.intValue=[sender intValue]; }
- (void)takeIntegerValueFrom:(id)sender { self.integerValue=[sender integerValue]; }
- (void)takeObjectValueFrom:(id)sender { self.objectValue=[sender objectValue]; }
- (void)takeStringValueFrom:(id)sender { self.stringValue=[sender stringValue]; }
- (NSInteger)state {
    return self.integerValue;
}
- (void)setState:(NSInteger)n {
    self.integerValue = n;
}
- (NSSize)cellSize {
    return [self cellSizeForBounds:NSMakeRect(0, 0, 100000, 100000)];
}
- (NSSize)cellSizeForBounds:(NSRect)bounds {
    NSSize s = [self.stringValue sizeWithAttributes:@{NSFontAttributeName:self.font}];
    return NSMakeSize(s.width + 8, s.height + 4);
}
- (NSRect)drawingRectForBounds:(NSRect)bounds {
    return self.bezeled ? NSInsetRect(bounds, 2, 2) : self.bordered ? NSInsetRect(bounds,1,1) : bounds;
}
- (void)drawWithFrame:(NSRect)frame inView:(NSView *)view {
    if (self.bezeled || self.bordered) {
        [NSColor.grayColor setFill];
        NSFrameRect(frame);
    }
    [self drawInteriorWithFrame:[self drawingRectForBounds:frame] inView:view];
}
- (void)drawInteriorWithFrame:(NSRect)rect inView:(NSView *)view {
    NSDictionary *attributes=@{
            NSFontAttributeName:self.font,
            NSForegroundColorAttributeName : self.enabled ? NSColor.controlTextColor : NSColor.disabledControlTextColor
    };
    NSSize size=[self.stringValue sizeWithAttributes:attributes];
    if (size.width<rect.size.width && (self.alignment==NSTextAlignmentCenter || self.alignment==NSTextAlignmentRight ||
            (self.alignment==NSTextAlignmentNatural && self.userInterfaceLayoutDirection==NSUserInterfaceLayoutDirectionRightToLeft))) {
        rect.origin.x+=(rect.size.width-size.width)*(self.alignment==NSTextAlignmentCenter ? .5 : 1);
        rect.size.width=size.width;
    }
    [self.stringValue drawInRect:rect withAttributes:attributes];
}
- (id)copyWithZone:(NSZone *)zone {
    NSCell *copy = [[[self class] alloc] init];
    copy.objectValue = _value;
    copy->_cFlags = _cFlags;
    copy->_sendActionMask=_sendActionMask;
    copy->_hasExplicitActionMask=_hasExplicitActionMask;
    copy->_sendsActionOnEndEditing=_sendsActionOnEndEditing;
    copy->_cellBordered = _cellBordered;
    copy.alignment=self.alignment;
    copy.tag = _tag;
    copy.image = _image;
    copy.font = self.font;
    copy.formatter = self.formatter;
    copy.controlSize = _cellControlSize;
    copy->_layoutDirection=_layoutDirection;copy->_explicitLayoutDirection=_explicitLayoutDirection;
    return copy;
}
- (BOOL)startTrackingAt:(NSPoint)point inView:(NSView *)view { return self.enabled; }
- (BOOL)continueTracking:(NSPoint)last at:(NSPoint)current inView:(NSView *)view { return self.enabled; }
- (void)stopTracking:(NSPoint)last at:(NSPoint)current inView:(NSView *)view mouseIsUp:(BOOL)up {}
- (BOOL)trackMouse:(NSEvent *)event inRect:(NSRect)rect ofView:(NSView *)view untilMouseUp:(BOOL)untilMouseUp {
    NSPoint last = [view convertPoint:event.locationInWindow fromView:nil];
    if (![self startTrackingAt:last inView:view]) return NO;
    NSUInteger up = event.type == NSEventTypeRightMouseDown ? NSEventTypeRightMouseUp :
                    event.type == NSEventTypeOtherMouseDown ? NSEventTypeOtherMouseUp : NSEventTypeLeftMouseUp;
    NSUInteger drag = up == NSEventTypeRightMouseUp ? NSEventTypeRightMouseDragged :
                      up == NSEventTypeOtherMouseUp ? NSEventTypeOtherMouseDragged : NSEventTypeLeftMouseDragged;
    NSEventMask mask = NSEventMaskFromType(up) | NSEventMaskFromType(drag);
    [self retain];[view retain];
    NSTimer *periodic=nil;
    BOOL stopped=NO;
    void (^send)(NSEventType)=^(NSEventType type) {
        if (![self mineSendsActionOnType:type]) return;
        NSActionCell *cell=[self isKindOfClass:NSActionCell.class] ? (NSActionCell *)self : nil;
        if ([view isKindOfClass:NSControl.class]) {
            NSControl *control=(NSControl *)view;
            [control sendAction:cell.action ?: control.action to:cell.target ?: control.target];
        } else if (cell.action) [NSApplication.sharedApplication sendAction:cell.action to:cell.target from:view];
    };
    @try {
    send(event.type);
    if ([self mineSendsActionOnType:NSEventTypePeriodic]) {
        periodic=[[NSTimer alloc] initWithFireDate:[NSDate dateWithTimeIntervalSinceNow:.45]
            interval:.08 repeats:YES block:^(NSTimer *timer) { send(NSEventTypePeriodic); }];
        [NSRunLoop.mainRunLoop addTimer:periodic forMode:NSRunLoopCommonModes];
    }
    while (view.window && !view.hiddenOrHasHiddenAncestor) {
        NSEvent *next = [NSApp nextEventMatchingMask:mask untilDate:[NSDate dateWithTimeIntervalSinceNow:.1]
                                            inMode:NSEventTrackingRunLoopMode dequeue:YES];
        if (!next || next.windowNumber != event.windowNumber) continue;
        NSPoint current = [view convertPoint:next.locationInWindow fromView:nil];
        if (next.type == up) {
            [self stopTracking:last at:current inView:view mouseIsUp:YES];
            stopped=YES;
            BOOL accepted=untilMouseUp || NSPointInRect(current,rect);
            if (accepted) send(next.type);
            return accepted;
        }
        if ((!untilMouseUp && !NSPointInRect(current,rect)) || ![self continueTracking:last at:current inView:view]) {
            [self stopTracking:last at:current inView:view mouseIsUp:NO];
            stopped=YES;
            return NO;
        }
        send(next.type);
        last = current;
    }
    return NO;
    } @finally {
        [periodic invalidate];[periodic release];
        if (!stopped) [self stopTracking:last at:last inView:view mouseIsUp:NO];
        [view release];[self release];
    }
}
- (void)dealloc {
    [_value release];
    [_representedObject release];
    [_image release];
    [_cellFont release];
    [_formatter release];
    [super dealloc];
}
@end
@implementation NSActionCell {
    __weak id _actionTarget;
}
@synthesize action = _action;
- (id)target {
    return _actionTarget;
}
- (void)setTarget:(id)target {
    _actionTarget = target;
}
- (id)copyWithZone:(NSZone *)zone {
    NSActionCell *c = [super copyWithZone:zone];
    c.target = self.target;
    c.action = self.action;
    return c;
}
@end
size_t mine_NSActionCell_controlView_offset __asm__("_OBJC_IVAR_$_NSActionCell._controlView") = 32;

static char cellClassKey;
@implementation NSControl {
    NSCell *_cell;
    __weak id _target;
    SEL _action;
    NSInteger _tag;
    NSTimer *_trackingActionTimer;
    BOOL _trackingActionsActive;
    BOOL _ignoresMultiClick, _ignoringMultiClickSequence;
}
- (BOOL)ignoresMultiClick { return _ignoresMultiClick; }
- (void)setIgnoresMultiClick:(BOOL)value { _ignoresMultiClick=value; }
- (BOOL)mineHandleIgnoredMultiClick:(NSEvent *)event {
    NSEventType type=event.type;
    if(type==NSEventTypeLeftMouseDown) {
        if(_ignoringMultiClickSequence)_ignoringMultiClickSequence=NO;
        // The ordinary single-click path needs no additional tracking object,
        // timer, property lookup, or change to the control's normal action mask.
        if(event.clickCount<=1 || !self.ignoresMultiClick)return NO;
        _ignoringMultiClickSequence=YES;
        [super mouseDown:event];return YES;
    }
    if(!_ignoringMultiClickSequence)return NO;
    if(type==NSEventTypeLeftMouseDragged) { [super mouseDragged:event];return YES; }
    if(type==NSEventTypeLeftMouseUp) {
        _ignoringMultiClickSequence=NO;
        [super mouseUp:event];return YES;
    }
    return NO;
}
- (void)mouseDown:(NSEvent *)event { if(![self mineHandleIgnoredMultiClick:event])[super mouseDown:event]; }
- (void)mouseDragged:(NSEvent *)event { if(![self mineHandleIgnoredMultiClick:event])[super mouseDragged:event]; }
- (void)mouseUp:(NSEvent *)event { if(![self mineHandleIgnoredMultiClick:event])[super mouseUp:event]; }
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (void)takeDoubleValueFrom:(id)sender { self.doubleValue=[sender doubleValue]; }
- (void)takeFloatValueFrom:(id)sender { self.floatValue=[sender floatValue]; }
- (void)takeIntValueFrom:(id)sender { self.intValue=[sender intValue]; }
- (void)takeIntegerValueFrom:(id)sender { self.integerValue=[sender integerValue]; }
- (void)takeObjectValueFrom:(id)sender { self.objectValue=[sender objectValue]; }
- (void)takeStringValueFrom:(id)sender { self.stringValue=[sender stringValue]; }
- (BOOL)isContinuous { return self.cell.continuous; }
- (BOOL)continuous { return self.isContinuous; }
- (void)setContinuous:(BOOL)value { self.cell.continuous = value; [self mineRefreshTrackingTimer]; }
- (NSInteger)sendActionOn:(NSEventMask)mask {
    NSInteger previous=[self.cell sendActionOn:mask];
    [self mineRefreshTrackingTimer];
    return previous;
}
- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    if([self.cell isKindOfClass:NSButtonCell.class])
        [self.window mineButtonCellKeyEquivalentChanged:(NSButtonCell *)self.cell wasReturn:NO];
}
- (void)mineRefreshTrackingTimer {
    BOOL periodic=_trackingActionsActive && [self.cell mineSendsActionOnType:NSEventTypePeriodic];
    if (!periodic) {
        [_trackingActionTimer invalidate];[_trackingActionTimer release];_trackingActionTimer=nil;
    } else if (!_trackingActionTimer) {
        __weak NSControl *owner=self;
        _trackingActionTimer=[[NSTimer alloc] initWithFireDate:[NSDate dateWithTimeIntervalSinceNow:.45]
            interval:.08 repeats:YES block:^(NSTimer *timer) {
                NSControl *control=owner;
                if ([control.cell mineSendsActionOnType:NSEventTypePeriodic])
                    [control mineTrackingPeriodicAction];
            }];
        [NSRunLoop.mainRunLoop addTimer:_trackingActionTimer forMode:NSRunLoopCommonModes];
    }
}
- (void)mineBeginTrackingActions { _trackingActionsActive=YES;[self mineRefreshTrackingTimer]; }
- (void)mineEndTrackingActions { _trackingActionsActive=NO;[self mineRefreshTrackingTimer]; }
- (void)mineTrackingPeriodicAction { [self sendAction:self.action to:self.target]; }
- (void)viewWillMoveToWindow:(NSWindow *)window {
    if (!window) { _ignoringMultiClickSequence=NO;[self mineEndTrackingActions]; }
    [super viewWillMoveToWindow:window];
}
+ (void)initialize {
    if (self == [NSControl class]) {
        [self exposeBinding:NSValueBinding];
        [self exposeBinding:NSEnabledBinding];
    }
}
+ (Class)cellClass {
    for (Class c = self; c; c = class_getSuperclass(c)) {
        Class cls = objc_getAssociatedObject(c, &cellClassKey);
        if (cls)
            return cls;
        if (c == [NSControl class])
            break;
    }
    return [NSActionCell class];
}
+ (void)setCellClass:(Class)cls {
    if (cls && ![cls isSubclassOfClass:[NSCell class]])
        mineRaise(NSInvalidArgumentException, @"Expected an NSCell class");
    objc_setAssociatedObject(self, &cellClassKey, cls, OBJC_ASSOCIATION_ASSIGN);
}
- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _cell = [[[[self class] cellClass] alloc] init];
        _cell.controlView = self;
    }
    return self;
}
- (NSCell *)cell {
    return _cell;
}
- (void)setNeedsDisplay { [self setNeedsDisplay:YES]; }
- (NSFont *)font { return _cell.font; }
- (void)setFont:(NSFont *)font { _cell.font=font; }
- (NSTextAlignment)alignment { return _cell.alignment; }
- (void)setAlignment:(NSTextAlignment)alignment { _cell.alignment=alignment; }
- (NSControlSize)controlSize { return _cell.controlSize; }
- (void)setControlSize:(NSControlSize)size { _cell.controlSize=size; }
- (void)setCell:(NSCell *)cell {
    if (cell == _cell)
        return;
    [_cell setControlView:nil];
    [cell retain];
    [_cell release];
    _cell = cell;
    _cell.controlView = self;
    if([_cell isKindOfClass:NSButtonCell.class])
        [self.window mineButtonCellKeyEquivalentChanged:(NSButtonCell *)_cell wasReturn:NO];
    [self mineRefreshTrackingTimer];
    [self setNeedsDisplay:YES];
}
- (NSInteger)tag {
    return _tag;
}
- (void)setTag:(NSInteger)n {
    _tag = n;
}
- (id)target {
    return [_cell isKindOfClass:[NSActionCell class]] ? [(NSActionCell *)_cell target] : _target;
}
- (void)setTarget:(id)t {
    if ([_cell isKindOfClass:[NSActionCell class]])
        [(NSActionCell *)_cell setTarget:t];
    else
        _target = t;
}
- (SEL)action {
    return [_cell isKindOfClass:[NSActionCell class]] ? [(NSActionCell *)_cell action] : _action;
}
- (void)setAction:(SEL)s {
    if ([_cell isKindOfClass:[NSActionCell class]])
        [(NSActionCell *)_cell setAction:s];
    else
        _action = s;
}
- (BOOL)isEnabled {
    return _cell.enabled;
}
- (void)setEnabled:(BOOL)v {
    BOOL previous = _cell.enabled;
    _cell.enabled = v;
    if (previous != _cell.enabled)
        [self setNeedsDisplay:YES];
}
- (id)objectValue {
    return _cell.objectValue;
}
- (void)setObjectValue:(id)v {
    _cell.objectValue = v;
    [self setNeedsDisplay:YES];
}
- (NSString *)stringValue {
    return _cell.stringValue;
}
- (void)setStringValue:(NSString *)s {
    self.objectValue = [[(s ?: @"") copy] autorelease];
}
- (NSInteger)integerValue {
    return _cell.integerValue;
}
- (void)setIntegerValue:(NSInteger)n {
    self.objectValue = @(n);
}
- (int)intValue {
    return _cell.intValue;
}
- (void)setIntValue:(int)n {
    self.objectValue = @(n);
}
- (double)doubleValue {
    return _cell.doubleValue;
}
- (void)setDoubleValue:(double)n {
    self.objectValue = @(n);
}
- (float)floatValue {
    return _cell.floatValue;
}
- (void)setFloatValue:(float)n {
    self.objectValue = @(n);
}
- (BOOL)acceptsFirstResponder {
    return self.enabled;
}
- (BOOL)sendAction:(SEL)s to:(id)t {
    return [NSApplication.sharedApplication sendAction:s to:t from:self];
}
- (void)performClick:(id)sender {
    if (self.enabled)
        [self sendAction:self.action to:self.target];
}
- (void)sizeToFit {
    [self setFrameSize:_cell.cellSize];
}
- (NSSize)intrinsicContentSize {
    return _cell.cellSize;
}
- (NSRect)mineFrameForCell:(NSCell *)cell {
    return cell && cell==self.cell ? self.bounds : NSZeroRect;
}
- (void)drawCell:(NSCell *)cell {
    NSRect frame=[self mineFrameForCell:cell];
    if (NSIsEmptyRect(frame)) return;
    if (NSGraphicsContext.currentContext) [cell drawWithFrame:frame inView:self];
    else [self setNeedsDisplayInRect:frame];
}
- (void)drawCellInside:(NSCell *)cell {
    NSRect frame=[self mineFrameForCell:cell];
    if (NSIsEmptyRect(frame)) return;
    NSRect inside=[cell drawingRectForBounds:frame];
    if (NSGraphicsContext.currentContext) [cell drawInteriorWithFrame:inside inView:self];
    else [self setNeedsDisplayInRect:inside];
}
- (void)updateCell:(NSCell *)cell {
    NSRect frame=[self mineFrameForCell:cell];
    if (!NSIsEmptyRect(frame)) [self setNeedsDisplayInRect:frame];
}
- (void)updateCellInside:(NSCell *)cell {
    NSRect frame=[self mineFrameForCell:cell];
    if (!NSIsEmptyRect(frame)) [self setNeedsDisplayInRect:[cell drawingRectForBounds:frame]];
}
- (void)drawRect:(NSRect)dirty {
    [_cell drawWithFrame:self.bounds inView:self];
}
- (void)dealloc {
    [self mineEndTrackingActions];
    _cell.controlView = nil;
    [_cell release];
    [super dealloc];
}
@end
static MineButtonMetrics buttonMetrics(NSButtonCell *cell) {
    NSUInteger size=cell.controlSize<=NSControlSizeLarge ? cell.controlSize : NSControlSizeRegular;
    NSFont *font=cell.font;
    CGFloat line=ceil(font.ascender-font.descender+font.leading);
    CGFloat tight=fmax(1,floor(font.ascender-font.descender+font.leading));
    MineButtonMetrics m={NSEdgeInsetsZero,tight,floor(line+font.descender),0,6,0};
    m.last=tight-m.first;
    if([cell mineGetThemeMetrics:&m])return m;
    if(cell.buttonType==NSButtonTypeSwitch || cell.buttonType==NSButtonTypeRadio) {
        const CGFloat heights[]={18,cell.buttonType==NSButtonTypeRadio ? 15 : 16,12,22};
        const CGFloat leading[]={2,1,0,3},padding[]={26,22,20,28},markers[]={13,11,9,17};
        const CGFloat themePoints[]={13,11,9,15}, themeAscent[]={14,11,9,17};
        if(font.mineIsSystemFont && font.pointSize==themePoints[size]) {
            // Indicator captions use the native control's baseline even when
            // the installed system face has a different typographic line box.
            m.first=themeAscent[size]; m.last=3; m.height=m.first+m.last;
        }
        CGFloat margin=fmax(0,heights[size]-m.height)/2;
        m.insets=NSEdgeInsetsMake(margin,leading[size],margin,0);
        m.horizontalPadding=padding[size];m.marker=markers[size];
    } else if(cell.bordered && cell.bezelStyle==NSRoundedBezelStyle) {
        // Aqua public API measurements on macOS 26.6.2. These decoration
        // margins and baseline distances belong to controlSize, not its font.
        const NSEdgeInsets insets[]={{4,6,6,6},{3,5,6,5},{0,1,1,1},{5,5,5,5}};
        const CGFloat heights[]={22,18,15,30},first[]={15,13,10,19},last[]={7,5,5,11},padding[]={24,20,18,24};
        m.insets=insets[size];m.height=heights[size];m.first=first[size];m.last=last[size];m.horizontalPadding=padding[size];
        // Preserve the native theme sizes for normal fonts. An unusually tall
        // font still needs enough raw cell space to contain its line box.
        if(line>m.height+m.insets.top+m.insets.bottom) {
            m.first=fmax(m.first,ceil(font.ascender));
            m.last=fmax(m.last,ceil(-font.descender));
            m.height=m.first+m.last;
        }
    }
    return m;
}
static NSRect buttonBody(NSRect frame,MineButtonMetrics m,BOOL flipped) {
    frame.origin.x+=m.insets.left;
    frame.origin.y+=flipped ? m.insets.top : m.insets.bottom;
    frame.size.width=fmax(0,frame.size.width-m.insets.left-m.insets.right);
    frame.size.height=fmax(0,frame.size.height-m.insets.top-m.insets.bottom);
    return frame;
}
@implementation NSButtonCell {
@public uint32_t _bcFlags;
@private
    BOOL _pointerInside, _buttonBordered, _buttonTransparent;
    NSCellStyleMask _otherShowsStateBy, _otherHighlightsBy;
    NSBezelStyle _buttonBezel;
    NSImageScaling _buttonImageScaling;
    NSAttributedString *_attributedTitle, *_attributedAlternateTitle;
}
@dynamic font;
- (BOOL)mineGetThemeMetrics:(MineButtonMetrics *)metrics { return NO; }
@synthesize title = _title, alternateTitle = _alternateTitle, keyEquivalent = _key,
            keyEquivalentModifierMask = _flags, allowsMixedState = _allowsMixed;
@synthesize buttonType=_type, bordered=_buttonBordered, transparent=_buttonTransparent, bezelStyle=_buttonBezel;
@synthesize imagePosition=_imagePosition,imageDimsWhenDisabled=_imageDimsWhenDisabled;
- (NSString *)keyEquivalent { return _key; }
- (void)setKeyEquivalent:(NSString *)key {
    NSString *value=key ?: @"";
    if(_key==value || [_key isEqual:value])return;
    BOOL wasReturn=[_key isEqual:@"\r"] || [_key isEqual:@"\3"];
    NSString *copy=[value copy];[_key release];_key=copy;
    [self.controlView.window mineButtonCellKeyEquivalentChanged:self wasReturn:wasReturn];
    [self.controlView setNeedsDisplay:YES];
}
- (NSColor *)mineButtonTextColor {
    if(!self.enabled)return NSColor.disabledControlTextColor;
    return [self.controlView.window mineDefaultButtonHasKeyAppearance:self] ?
        NSColor.selectedControlTextColor : NSColor.controlTextColor;
}

- (NSCellStyleMask)showsStateBy {
    return _otherShowsStateBy | ((_bcFlags & 0x40000000u)?NSContentsCellMask:0) | ((_bcFlags & 0x20000000u)?NSChangeBackgroundCellMask:0) |
           ((_bcFlags & 0x10000000u)?NSChangeGrayCellMask:0);
}
- (void)setShowsStateBy:(NSCellStyleMask)value {
    _otherShowsStateBy=value & ~(NSContentsCellMask|NSChangeBackgroundCellMask|NSChangeGrayCellMask);
    _bcFlags=(_bcFlags & ~0x70000000u) | ((value&NSContentsCellMask)?0x40000000u:0) |
             ((value&NSChangeBackgroundCellMask)?0x20000000u:0) | ((value&NSChangeGrayCellMask)?0x10000000u:0);
}
- (NSCellStyleMask)highlightsBy {
    return _otherHighlightsBy | ((_bcFlags & 0x80000000u)?NSPushInCellMask:0) | ((_bcFlags & 0x08000000u)?NSContentsCellMask:0) |
           ((_bcFlags & 0x04000000u)?NSChangeBackgroundCellMask:0) | ((_bcFlags & 0x02000000u)?NSChangeGrayCellMask:0);
}
- (void)setHighlightsBy:(NSCellStyleMask)value {
    _otherHighlightsBy=value & ~(NSPushInCellMask|NSContentsCellMask|NSChangeBackgroundCellMask|NSChangeGrayCellMask);
    _bcFlags=(_bcFlags & ~0x8e000000u) | ((value&NSPushInCellMask)?0x80000000u:0) | ((value&NSContentsCellMask)?0x08000000u:0) |
             ((value&NSChangeBackgroundCellMask)?0x04000000u:0) | ((value&NSChangeGrayCellMask)?0x02000000u:0);
}
// A plain title and a copied rich title share the same visible string. Setting
// either plain property deliberately replaces its previous rich formatting.
- (void)mineTitleChanged {
    [self.controlView setNeedsDisplay:YES];
    [self.controlView invalidateIntrinsicContentSize];
}
- (NSString *)title { return _title; }
- (void)setTitle:(NSString *)title {
    NSString *value = title ?: @"";
    if (!_attributedTitle && [_title isEqualToString:value])
        return;
    NSString *copy=[value copy];
    [_title release];_title=copy;
    [_attributedTitle release];_attributedTitle=nil;
    [self mineTitleChanged];
}
- (NSString *)alternateTitle { return _alternateTitle; }
- (void)setAlternateTitle:(NSString *)title {
    NSString *value = title ?: @"";
    if (!_attributedAlternateTitle && [_alternateTitle isEqualToString:value])
        return;
    NSString *copy=[value copy];
    [_alternateTitle release];_alternateTitle=copy;
    [_attributedAlternateTitle release];_attributedAlternateTitle=nil;
    [self mineTitleChanged];
}
- (NSAttributedString *)mineTitle:(NSString *)title attributes:(NSAttributedString *)raw {
    NSMutableAttributedString *out=[[[NSMutableAttributedString alloc] initWithString:title
        attributes:@{NSFontAttributeName:self.font,
                     NSForegroundColorAttributeName:[self mineButtonTextColor]}] autorelease];
    [raw enumerateAttributesInRange:NSMakeRange(0,raw.length) options:0
        usingBlock:^(NSDictionary *attrs,NSRange range,BOOL *stop){[out addAttributes:attrs range:range];}];
    return out;
}
- (NSAttributedString *)attributedTitle {
    return _attributedTitle ?: [self mineTitle:_title attributes:nil];
}
- (void)setAttributedTitle:(NSAttributedString *)title {
    if(title && ![title isKindOfClass:NSAttributedString.class])
        mineRaise(NSInvalidArgumentException,@"Invalid attributed button title");
    NSAttributedString *copy=[title copy];NSString *plain=[(copy.string ?: @"") copy];
    [_attributedTitle release];_attributedTitle=copy;
    [_title release];_title=plain;[self mineTitleChanged];
}
- (NSAttributedString *)attributedAlternateTitle {
    return _attributedAlternateTitle ?: [self mineTitle:_alternateTitle attributes:nil];
}
- (void)setAttributedAlternateTitle:(NSAttributedString *)title {
    if(title && ![title isKindOfClass:NSAttributedString.class])
        mineRaise(NSInvalidArgumentException,@"Invalid attributed alternate button title");
    NSAttributedString *copy=[title copy];NSString *plain=[(copy.string ?: @"") copy];
    [_attributedAlternateTitle release];_attributedAlternateTitle=copy;
    [_alternateTitle release];_alternateTitle=plain;[self mineTitleChanged];
}
- (NSAttributedString *)mineRichTitleForAlternate:(BOOL)alternate {
    BOOL useAlternate=alternate && _alternateTitle.length;
    NSAttributedString *raw=useAlternate ? _attributedAlternateTitle : _attributedTitle;
    return raw ? [self mineTitle:useAlternate ? _alternateTitle : _title attributes:raw] : nil;
}
- (NSSize)mineSizeOfTitle:(NSString *)text rich:(NSAttributedString *)rich {
    return rich ? rich.size : [text sizeWithAttributes:@{NSFontAttributeName:self.font}];
}
- (NSImageScaling)imageScaling { return _buttonImageScaling; }
- (void)setImageScaling:(NSImageScaling)value {
    if(_buttonImageScaling==value)return;
    _buttonImageScaling=value;self.controlView.needsDisplay=YES;
}
- (void)setShowsBorderOnlyWhileMouseInside:(BOOL)value {
    _showsBorderOnlyWhileMouseInside=value;self.controlView.needsDisplay=YES;
}
- (void)mineSetPointerInside:(BOOL)inside {
    if(_pointerInside!=inside){_pointerInside=inside;if(_showsBorderOnlyWhileMouseInside)self.controlView.needsDisplay=YES;}
}
- (instancetype)init {
    if ((self = [super init])) {
        _title = [@"Button" copy];
        _alternateTitle = [@"" copy];
        _key = [@"" copy];
        _type = NSButtonTypeMomentaryPushIn;
        _buttonBordered=YES;self.bezeled=YES;_buttonBezel=NSRoundedBezelStyle;
        _imagePosition=NSImageLeft;_imageDimsWhenDisabled=YES;
        _buttonImageScaling=NSImageScaleNone;
        self.showsStateBy=NSNoCellMask;
        self.highlightsBy=NSPushInCellMask|NSChangeGrayCellMask;
        self.state = 0;
    }
    return self;
}
- (instancetype)initTextCell:(NSString *)s {
    if ((self = [self init]))
        self.title = s;
    return self;
}
- (void)setNextState {
    NSInteger next = self.state == 0 ? 1 : (self.state == 1 && _allowsMixed ? -1 : 0);
    if (_type == NSButtonTypeRadio)
        next = 1;
    self.state = next;
}
- (void)setButtonType:(NSButtonType)type {
    _type=type;
    switch(type) {
        case NSButtonTypeMomentaryLight:self.highlightsBy=NSChangeBackgroundCellMask;self.showsStateBy=0;break;
        case NSButtonTypeMomentaryChange:self.highlightsBy=NSContentsCellMask;self.showsStateBy=0;break;
        case NSButtonTypePushOnPushOff:self.highlightsBy=NSPushInCellMask|NSChangeGrayCellMask;self.showsStateBy=NSChangeBackgroundCellMask;break;
        case NSButtonTypeOnOff:self.highlightsBy=NSChangeBackgroundCellMask|NSChangeGrayCellMask;self.showsStateBy=self.highlightsBy;break;
        case NSButtonTypeToggle:self.highlightsBy=NSPushInCellMask|NSContentsCellMask;self.showsStateBy=NSContentsCellMask;break;
        case NSButtonTypeSwitch:case NSButtonTypeRadio:
            self.highlightsBy=NSContentsCellMask;self.showsStateBy=NSContentsCellMask;
            _buttonBordered=NO;self.bezeled=NO;break;
        default:self.highlightsBy=NSPushInCellMask|NSChangeGrayCellMask;self.showsStateBy=0;break;
    }
    self.controlView.needsDisplay=YES;[self.controlView invalidateIntrinsicContentSize];
}
- (void)setBordered:(BOOL)value { _buttonBordered=value;self.controlView.needsDisplay=YES; }
- (void)setTransparent:(BOOL)value { _buttonTransparent=value;self.controlView.needsDisplay=YES; }
- (void)setBezelStyle:(NSBezelStyle)value { _buttonBezel=value;self.controlView.needsDisplay=YES; }
- (NSSize)cellSizeForBounds:(NSRect)bounds {
    NSSize s=[self mineAlignmentSize];MineButtonMetrics m=buttonMetrics(self);
    return NSMakeSize(s.width+m.insets.left+m.insets.right,s.height+m.insets.top+m.insets.bottom);
}
- (NSSize)mineAlignmentSize {
    NSAttributedString *rich=[self mineRichTitleForAlternate:NO];
    NSSize s=[self mineSizeOfTitle:self.title rich:rich];MineButtonMetrics m=buttonMetrics(self);
    if(rich)m.height=fmax(m.height,s.height);
    if(_type==NSButtonTypeSwitch || _type==NSButtonTypeRadio)
        return NSMakeSize(ceil(m.horizontalPadding+s.width),m.height);
    // The regular empty-title disclosure control has a fixed theme size,
    // independent of its image, image position and on/off state.
    if(_buttonBezel==NSDisclosureBezelStyle && self.controlSize==NSControlSizeRegular && !self.title.length)
        return NSMakeSize(13,13);
    NSSize image=[self.image isKindOfClass:NSImage.class] ? [(NSImage *)self.image size] : NSZeroSize;
    if(!self.title.length || _imagePosition==NSImageOnly)return NSMakeSize(ceil(fmax(m.horizontalPadding,image.width+4)),fmax(m.height,image.height+4));
    return NSMakeSize(ceil(m.horizontalPadding+s.width+image.width+(image.width ? 4 : 0)),fmax(m.height,image.height ? image.height+4 : 0));
}
- (void)mineDrawText:(NSString *)text rich:(NSAttributedString *)rich inFrame:(NSRect)frame leading:(BOOL)leading flipped:(BOOL)flipped {
    if(rich) {
        NSSize size=rich.size;
        NSPoint origin=NSMakePoint(leading ? NSMinX(frame) : NSMidX(frame)-size.width/2,
                                  NSMidY(frame)-size.height/2);
        [rich drawAtPoint:origin];return;
    }
    NSDictionary *attrs=@{NSFontAttributeName:self.font,
        NSForegroundColorAttributeName:[self mineButtonTextColor]};
    NSSize size=[text sizeWithAttributes:attrs];
    MineButtonMetrics m=buttonMetrics(self);
    CGFloat extra=(frame.size.height-m.height)/2;
    CGFloat y=flipped ? NSMinY(frame)+extra+m.first-self.font.ascender :
                       NSMinY(frame)+extra+m.last+self.font.descender;
    [text drawAtPoint:NSMakePoint(leading ? NSMinX(frame) : NSMidX(frame)-size.width/2,y) withAttributes:attrs];
}
- (void)drawInteriorWithFrame:(NSRect)frame inView:(NSView *)view {
    NSCellStyleMask effects=(self.highlighted ? self.highlightsBy : 0)|(self.state ? self.showsStateBy : 0);
    BOOL alternate=(effects&NSContentsCellMask)!=0;
    if(effects&NSPushInCellMask){frame.origin.x+=1;frame.origin.y+=view.isFlipped ? 1 : -1;}
    NSString *text=alternate && _alternateTitle.length ? _alternateTitle : _title;
    NSAttributedString *rich=[self mineRichTitleForAlternate:alternate];
    NSImage *image=alternate && self.alternateImage ? self.alternateImage : self.image;
    NSCellImagePosition position=_imagePosition;
    if(position==NSImageLeading)position=self.userInterfaceLayoutDirection==NSUserInterfaceLayoutDirectionRightToLeft ? NSImageRight : NSImageLeft;
    if(position==NSImageTrailing)position=self.userInterfaceLayoutDirection==NSUserInterfaceLayoutDirectionRightToLeft ? NSImageLeft : NSImageRight;
    if([image isKindOfClass:NSImage.class] && position!=NSNoImage) {
        NSSize size=image.size, available=frame.size;
        if(text.length && position!=NSImageOnly && position!=NSImageOverlaps) {
            NSSize titleSize=[self mineSizeOfTitle:text rich:rich];
            if(position==NSImageLeft || position==NSImageRight)available.width=fmax(0,available.width-titleSize.width-4);
            else if(position==NSImageAbove || position==NSImageBelow)available.height=fmax(0,available.height-titleSize.height-4);
        }
        if(_buttonImageScaling!=NSImageScaleNone && size.width>0 && size.height>0) {
            if(_buttonImageScaling==NSImageScaleAxesIndependently)size=available;
            else {
                CGFloat horizontal=available.width/size.width,vertical=available.height/size.height;
                CGFloat factor=horizontal<vertical ? horizontal : vertical;
                if(_buttonImageScaling==NSImageScaleProportionallyDown && factor>1)factor=1;
                size=NSMakeSize(size.width*factor,size.height*factor);
            }
        }
        NSRect imageRect=NSMakeRect(NSMidX(frame)-size.width/2,NSMidY(frame)-size.height/2,size.width,size.height);
        if(text.length && position!=NSImageOnly) {
            NSSize ts=[self mineSizeOfTitle:text rich:rich];
            if(position==NSImageLeft || position==NSImageRight) {
                CGFloat left=NSMidX(frame)-(ts.width+size.width+4)/2;
                imageRect.origin.x=position==NSImageLeft ? left : left+ts.width+4;
                frame=NSMakeRect(position==NSImageLeft ? left+size.width+4 : left,frame.origin.y,ts.width,frame.size.height);
            } else if(position==NSImageAbove || position==NSImageBelow) {
                BOOL above=position==NSImageAbove;
                CGFloat groupY=NSMidY(frame)-(size.height+ts.height+4)/2;
                imageRect.origin.y=(above!=view.isFlipped) ? groupY+ts.height+4 : groupY;
                frame.origin.y=(above!=view.isFlipped) ? groupY : groupY+size.height+4;frame.size.height=ts.height;
            }
        }
        [image drawInRect:imageRect fromRect:NSZeroRect operation:NSCompositeSourceOver
                 fraction:!self.enabled && _imageDimsWhenDisabled ? .45 : 1];
        if(!text.length || position==NSImageOnly)return;
    }
    [self mineDrawText:text rich:rich inFrame:frame leading:NO flipped:view.isFlipped];
}
- (void)mineDrawIndicatorWithFrame:(NSRect)frame inView:(NSView *)view {
    MineButtonMetrics metrics=buttonMetrics(self);
    CGFloat side=frame.size.height<metrics.marker ? frame.size.height : metrics.marker;
    BOOL rtl=self.userInterfaceLayoutDirection==NSUserInterfaceLayoutDirectionRightToLeft;
    NSRect marker=NSMakeRect(rtl ? NSMaxX(frame)-side : NSMinX(frame),NSMidY(frame)-side/2,side,side);
    NSRect edge=NSInsetRect(marker,.5,.5);
    NSBezierPath *shape=_type==NSButtonTypeRadio ? [NSBezierPath bezierPathWithOvalInRect:edge] :
        [NSBezierPath bezierPathWithRoundedRect:edge xRadius:2 yRadius:2];
    BOOL selected=self.state!=0 && (self.showsStateBy&NSContentsCellMask)!=0;
    NSColor *accent=self.enabled ? NSColor.alternateSelectedControlColor : NSColor.disabledControlTextColor;
    NSColor *face=selected ? accent : NSColor.controlBackgroundColor;
    if(self.highlighted && self.highlightsBy)face=[face blendedColorWithFraction:.15 ofColor:NSColor.controlTextColor];
    [face setFill];[shape fill];
    [(selected ? accent : [NSColor.controlTextColor colorWithAlphaComponent:self.enabled ? .45 : .2]) setStroke];
    shape.lineWidth=1;[shape stroke];
    if(selected) {
        NSColor *ink=self.enabled ? NSColor.selectedControlTextColor : NSColor.controlBackgroundColor;
        [ink setFill];[ink setStroke];
        CGFloat unit=side/13;
        if(_type==NSButtonTypeRadio && self.state>0)
            [[NSBezierPath bezierPathWithOvalInRect:NSInsetRect(marker,4*unit,4*unit)] fill];
        else {
            NSBezierPath *mark=[NSBezierPath bezierPath];mark.lineWidth=1.7*unit;mark.lineCapStyle=NSRoundLineCapStyle;mark.lineJoinStyle=NSRoundLineJoinStyle;
            if(self.state<0) { [mark moveToPoint:NSMakePoint(NSMinX(marker)+3*unit,NSMidY(marker))];[mark lineToPoint:NSMakePoint(NSMaxX(marker)-3*unit,NSMidY(marker))]; }
            else {
                CGFloat y1=view.isFlipped ? 6 : 7,y2=view.isFlipped ? 9 : 4,y3=view.isFlipped ? 3 : 10;
                [mark moveToPoint:NSMakePoint(NSMinX(marker)+3*unit,NSMinY(marker)+y1*unit)];
                [mark lineToPoint:NSMakePoint(NSMinX(marker)+5.5*unit,NSMinY(marker)+y2*unit)];
                [mark lineToPoint:NSMakePoint(NSMinX(marker)+10*unit,NSMinY(marker)+y3*unit)];
            }[mark stroke];
        }
    }
    NSRect label=frame;label.size.width=fmax(0,label.size.width-side-4);if(!rtl)label.origin.x+=side+4;
    NSString *text=((self.highlighted && (self.highlightsBy&NSContentsCellMask)) || (selected && (self.showsStateBy&NSContentsCellMask))) && _alternateTitle.length ? _alternateTitle : _title;
    BOOL alternate=((self.highlighted && (self.highlightsBy&NSContentsCellMask)) || (selected && (self.showsStateBy&NSContentsCellMask)));
    [self mineDrawText:text rich:[self mineRichTitleForAlternate:alternate] inFrame:label leading:!rtl flipped:view.isFlipped];
}
- (void)drawWithFrame:(NSRect)frame inView:(NSView *)view {
    if(_buttonTransparent)return;
    frame=buttonBody(frame,buttonMetrics(self),view.isFlipped);
    if(_type==NSButtonTypeSwitch || _type==NSButtonTypeRadio) { [self mineDrawIndicatorWithFrame:frame inView:view];return; }
    NSCellStyleMask effects=(self.highlighted ? self.highlightsBy : 0)|(self.state ? self.showsStateBy : 0);
    BOOL down=(effects&(NSChangeGrayCellMask|NSChangeBackgroundCellMask))!=0;
    if(_buttonBordered && (!_showsBorderOnlyWhileMouseInside || _pointerInside || self.highlighted)) {
        if(_buttonBezel==NSDisclosureBezelStyle) {
            NSBezierPath *arrow=[NSBezierPath bezierPath];CGFloat x=NSMidX(frame),y=NSMidY(frame);
            if(self.state==NSControlStateValueOn) {
                CGFloat halfWidth=(frame.size.width<8 ? frame.size.width/2 : 4),halfHeight=(frame.size.height<6 ? frame.size.height/2 : 3);
                CGFloat direction=(view ? view.isFlipped : NSGraphicsContext.currentContext.isFlipped) ? 1 : -1;
                [arrow moveToPoint:NSMakePoint(x-halfWidth,y-direction*halfHeight)];
                [arrow lineToPoint:NSMakePoint(x,y+direction*halfHeight)];
                [arrow lineToPoint:NSMakePoint(x+halfWidth,y-direction*halfHeight)];
            } else {
                CGFloat halfWidth=(frame.size.width<6 ? frame.size.width/2 : 3),halfHeight=(frame.size.height<8 ? frame.size.height/2 : 4);
                CGFloat direction=self.userInterfaceLayoutDirection==NSUserInterfaceLayoutDirectionRightToLeft ? -1 : 1;
                [arrow moveToPoint:NSMakePoint(x-direction*halfWidth,y-halfHeight)];
                [arrow lineToPoint:NSMakePoint(x+direction*halfWidth,y)];
                [arrow lineToPoint:NSMakePoint(x-direction*halfWidth,y+halfHeight)];
            }
            [arrow closePath];
            [([self mineButtonTextColor]) setFill];[arrow fill];
        }
        if(_buttonBezel!=NSDisclosureBezelStyle) {
            NSRect edge=NSInsetRect(frame,.5,.5);CGFloat radius=5;
            if(_buttonBezel==NSRegularSquareBezelStyle || _buttonBezel==NSShadowlessSquareBezelStyle || _buttonBezel==NSTexturedSquareBezelStyle || _buttonBezel==NSSmallSquareBezelStyle)radius=1;
            NSBezierPath *shape=(_buttonBezel==NSCircularBezelStyle || _buttonBezel==NSHelpButtonBezelStyle) ? [NSBezierPath bezierPathWithOvalInRect:edge] :
                [NSBezierPath bezierPathWithRoundedRect:edge xRadius:radius yRadius:radius];
            NSColor *face=[view.window mineDefaultButtonHasKeyAppearance:self] ? NSColor.alternateSelectedControlColor : NSColor.controlColor;
            if(down)face=[face blendedColorWithFraction:.18 ofColor:NSColor.controlTextColor];
            if(!self.enabled)face=[face blendedColorWithFraction:.5 ofColor:NSColor.controlBackgroundColor];
            [face setFill];[shape fill];[[NSColor.controlTextColor colorWithAlphaComponent:self.enabled ? .35 : .18] setStroke];shape.lineWidth=1;[shape stroke];
        }
    }
    [self drawInteriorWithFrame:frame inView:view];
}
- (id)copyWithZone:(NSZone *)zone {
    NSButtonCell *copy = [super copyWithZone:zone];
    copy.title = _title;
    copy.alternateTitle = _alternateTitle;
    if(_attributedTitle)copy.attributedTitle=_attributedTitle;
    if(_attributedAlternateTitle)copy.attributedAlternateTitle=_attributedAlternateTitle;
    copy.font = self.font;
    copy.alternateImage = _alternateImage;
    copy.keyEquivalent = _key;
    copy.keyEquivalentModifierMask = _flags;
    copy.buttonType = _type;
    copy.bordered=_buttonBordered;copy.bezeled=self.bezeled;copy.bezelStyle=_buttonBezel;copy.transparent=_buttonTransparent;
    copy.imagePosition=_imagePosition;copy.imageDimsWhenDisabled=_imageDimsWhenDisabled;
    copy.imageScaling=_buttonImageScaling;
    copy.allowsMixedState = _allowsMixed;
    copy.showsStateBy=self.showsStateBy;copy.highlightsBy=self.highlightsBy;
    copy.showsBorderOnlyWhileMouseInside=_showsBorderOnlyWhileMouseInside;
    return copy;
}
- (void)dealloc {
    [_title release];
    [_alternateTitle release];
    [_attributedTitle release];
    [_attributedAlternateTitle release];
    [_alternateImage release];
    [_key release];
    [super dealloc];
}
@end
@implementation NSButton {
    BOOL _tracking;
    BOOL _trackingActivated;
}
+ (void)initialize {
    if (self == [NSButton class]) {
        [self setCellClass:[NSButtonCell class]];
        [self exposeBinding:NSTitleBinding];
    }
}
+ (instancetype)buttonWithTitle:(NSString *)title target:(id)t action:(SEL)a {
    NSButton *button = [[[self alloc] initWithFrame:NSZeroRect] autorelease];
    button.title = title;
    button.target = t;
    button.action = a;
    [button sizeToFit];
    return button;
}
+ (instancetype)checkboxWithTitle:(NSString *)title target:(id)t action:(SEL)a {
    NSButton *button = [self buttonWithTitle:title target:t action:a];
    [button setButtonType:NSButtonTypeSwitch];
    return button;
}
+ (instancetype)radioButtonWithTitle:(NSString *)title target:(id)t action:(SEL)a {
    NSButton *button = [self buttonWithTitle:title target:t action:a];
    [button setButtonType:NSButtonTypeRadio];
    return button;
}
- (NSImage *)image { return self.cell.image; }
- (void)setImage:(NSImage *)image { self.cell.image=image; self.needsDisplay=YES; }
- (NSImage *)alternateImage { return [(NSButtonCell *)self.cell alternateImage]; }
- (void)setAlternateImage:(NSImage *)image { [(NSButtonCell *)self.cell setAlternateImage:image]; self.needsDisplay=YES; }
- (NSImageScaling)imageScaling { return [(NSButtonCell *)self.cell imageScaling]; }
- (void)setImageScaling:(NSImageScaling)value { [(NSButtonCell *)self.cell setImageScaling:value]; }
- (NSButtonCell *)mineButtonCell {
    return (NSButtonCell *)self.cell;
}
- (BOOL)isHighlighted { return self.cell.highlighted; }
- (void)highlight:(BOOL)flag {
    if (self.cell.highlighted == flag) return;
    self.cell.highlighted=flag;
    [self setNeedsDisplay:YES];
}
- (NSEdgeInsets)alignmentRectInsets { return buttonMetrics(self.mineButtonCell).insets; }
- (NSSize)intrinsicContentSize { return [self.mineButtonCell mineAlignmentSize]; }
- (CGFloat)firstBaselineOffsetFromTop {
    MineButtonMetrics m=buttonMetrics(self.mineButtonCell);
    return m.first+([self.mineButtonCell mineAlignmentSize].height-m.height)/2;
}
- (CGFloat)lastBaselineOffsetFromBottom {
    MineButtonMetrics m=buttonMetrics(self.mineButtonCell);
    return m.last+([self.mineButtonCell mineAlignmentSize].height-m.height)/2;
}
- (NSString *)title {
    return self.mineButtonCell.title;
}
- (void)setTitle:(NSString *)s {
    self.mineButtonCell.title = s;
    [self setNeedsDisplay:YES];
}
- (NSString *)alternateTitle {
    return self.mineButtonCell.alternateTitle;
}
- (void)setAlternateTitle:(NSString *)s {
    self.mineButtonCell.alternateTitle = s;
    [self setNeedsDisplay:YES];
}
- (NSAttributedString *)attributedTitle { return self.mineButtonCell.attributedTitle; }
- (void)setAttributedTitle:(NSAttributedString *)title { self.mineButtonCell.attributedTitle=title; }
- (NSAttributedString *)attributedAlternateTitle { return self.mineButtonCell.attributedAlternateTitle; }
- (void)setAttributedAlternateTitle:(NSAttributedString *)title { self.mineButtonCell.attributedAlternateTitle=title; }
- (NSString *)keyEquivalent {
    return self.mineButtonCell.keyEquivalent;
}
- (void)setKeyEquivalent:(NSString *)s {
    self.mineButtonCell.keyEquivalent = s;
}
- (NSUInteger)keyEquivalentModifierMask {
    return self.mineButtonCell.keyEquivalentModifierMask;
}
- (void)setKeyEquivalentModifierMask:(NSUInteger)f {
    self.mineButtonCell.keyEquivalentModifierMask = f;
}
- (NSButtonType)buttonType { return self.mineButtonCell.buttonType; }
- (BOOL)isBordered { return self.mineButtonCell.isBordered; }
- (void)setBordered:(BOOL)value { self.mineButtonCell.bordered=value; }
- (BOOL)isTransparent { return self.mineButtonCell.isTransparent; }
- (void)setTransparent:(BOOL)value { self.mineButtonCell.transparent=value; }
- (NSBezelStyle)bezelStyle { return self.mineButtonCell.bezelStyle; }
- (void)setBezelStyle:(NSBezelStyle)value { self.mineButtonCell.bezelStyle=value; }
- (NSCellImagePosition)imagePosition { return self.mineButtonCell.imagePosition; }
- (void)setImagePosition:(NSCellImagePosition)value { self.mineButtonCell.imagePosition=value;self.needsDisplay=YES; }
- (void)setButtonType:(NSButtonType)t {
    self.mineButtonCell.buttonType = t;
    [self setNeedsDisplay:YES];
}
- (NSInteger)state {
    return self.integerValue;
}
- (void)setState:(NSInteger)s {
    self.objectValue = @(s < 0 ? (self.allowsMixedState ? -1 : 1) : s ? 1 : 0);
}
- (BOOL)allowsMixedState {
    return self.mineButtonCell.allowsMixedState;
}
- (void)setAllowsMixedState:(BOOL)b {
    self.mineButtonCell.allowsMixedState = b;
    if (!b && self.state < 0)
        self.state = 1;
}
- (void)setNextState {
    self.state = self.state == 0 ? 1 : self.state == 1 && self.allowsMixedState ? -1 : 0;
}
- (void)mineApplyClickState {
    NSButtonType type = self.mineButtonCell.buttonType;
    if (type == NSButtonTypeRadio) {
        self.state = 1;
        for (NSButton *other in self.superview.subviews)
            if (other != self && [other isKindOfClass:NSButton.class] &&
                other.mineButtonCell.buttonType == type && other.target == self.target &&
                other.action == self.action)
                other.state = 0;
    } else if (type == NSButtonTypeSwitch || type == NSButtonTypeToggle ||
               type == NSButtonTypeOnOff || type == NSButtonTypePushOnPushOff)
        [self setNextState];
}
- (void)performClick:(id)sender {
    if (!self.enabled) return;
    [self mineApplyClickState];
    [super performClick:sender];
}
- (void)mineSendTrackingClick {
    if (!self.enabled) return;
    if (!_trackingActivated) { [self mineApplyClickState];_trackingActivated=YES; }
    [super performClick:self];
}
- (void)mineTrackingPeriodicAction {
    if (_tracking && self.cell.highlighted) [self mineSendTrackingClick];
}
- (void)mouseDown:(NSEvent *)event {
    if([self mineHandleIgnoredMultiClick:event])return;
    if (self.enabled) {
        _tracking = YES;
        _trackingActivated=NO;
        [self highlight:YES];
        [self mineBeginTrackingActions];
        if ([self.cell mineSendsActionOnType:NSEventTypeLeftMouseDown]) [self mineSendTrackingClick];
    }
}
- (void)mouseDragged:(NSEvent *)e {
    if([self mineHandleIgnoredMultiClick:e])return;
    if (_tracking) {
        [self highlight:[self mouse:[self convertPoint:e.locationInWindow fromView:nil] inRect:self.bounds]];
        if (self.cell.highlighted && [self.cell mineSendsActionOnType:NSEventTypeLeftMouseDragged])
            [self mineSendTrackingClick];
    }
}
- (void)mouseUp:(NSEvent *)e {
    if([self mineHandleIgnoredMultiClick:e])return;
    if (!_tracking)
        return;
    _tracking = NO;
    [self mineEndTrackingActions];
    [self highlight:NO];
    if ([self mouse:[self convertPoint:e.locationInWindow fromView:nil] inRect:self.bounds]) {
        if ([self.cell mineSendsActionOnType:NSEventTypeLeftMouseUp]) [self mineSendTrackingClick];
        else if (!_trackingActivated && self.enabled) [self mineApplyClickState];
    }
    _trackingActivated=NO;
}
- (void)viewWillMoveToWindow:(NSWindow *)window {
    if (!window) { _tracking=NO;_trackingActivated=NO;[self highlight:NO]; }
    [super viewWillMoveToWindow:window];
}
- (BOOL)performKeyEquivalent:(NSEvent *)e {
    if([self.window mineIsDefaultButtonKey:e] &&
       (self.window.defaultButtonCell==self.cell || [self.keyEquivalent isEqual:@"\r"] || [self.keyEquivalent isEqual:@"\3"]))
        return self.window.defaultButtonCell==self.cell && [self.window minePerformDefaultButtonForEvent:e];
    if (self.enabled && !self.isHiddenOrHasHiddenAncestor && e.type == NSEventTypeKeyDown &&
        self.keyEquivalent.length &&
        [self.keyEquivalent caseInsensitiveCompare:e.charactersIgnoringModifiers] ==
            NSOrderedSame &&
        (e.modifierFlags & (NSEventModifierFlagShift | NSEventModifierFlagControl |
                            NSEventModifierFlagOption | NSEventModifierFlagCommand)) ==
            self.keyEquivalentModifierMask) {
        [self performClick:self];
        return YES;
    }
    return [super performKeyEquivalent:e];
}
@end
