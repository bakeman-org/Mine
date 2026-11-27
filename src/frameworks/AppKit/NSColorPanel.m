/* SPDX-License-Identifier: MIT -- shared color panel over Mine's NSColor model. */
#import "AppKitPrivate.h"
#import <AppKit/NSColorPanel.h>
#include <math.h>

@interface MinePanelColorPreview : NSView
@property(nonatomic, retain) NSColor *color;
@end

static BOOL switchingWells;
static NSMutableSet *activeWells;
@implementation NSColorWell {
    NSColor *_color;
    BOOL _active;
}
+ (instancetype)colorWellWithStyle:(NSColorWellStyle)style {
    NSColorWell *well = [[[self alloc] initWithFrame:NSMakeRect(0,0,44,27)] autorelease];
    well.colorWellStyle = style;
    return well;
}
- (instancetype)initWithFrame:(NSRect)rect {
    if ((self = [super initWithFrame:rect])) {
        _color = [NSColor.blackColor retain];
        _bordered = YES;
    }
    return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [super initWithCoder:coder])) {
        self.color = [coder decodeObjectForKey:@"NSColor"] ?: NSColor.blackColor;
        self.bordered = ![coder containsValueForKey:@"NSBordered"] || [coder decodeBoolForKey:@"NSBordered"];
        self.supportsAlpha = [coder decodeBoolForKey:@"NSSupportsAlpha"];
        self.colorWellStyle = [coder decodeIntegerForKey:@"NSColorWellStyle"];
    }
    return self;
}
- (NSColor *)color { return _color; }
- (void)setColor:(NSColor *)color {
    if (![color isKindOfClass:NSColor.class] || [_color isEqual:color]) return;
    [color retain]; [_color release]; _color = color;
    self.needsDisplay = YES;
    if (_active && !switchingWells) {
        switchingWells = YES;
        @try { NSColorPanel.sharedColorPanel.color = color; }
        @finally { switchingWells = NO; }
    }
}
- (id)objectValue { return _color; }
- (void)setObjectValue:(id)value { if ([value isKindOfClass:NSColor.class]) self.color = value; }
- (BOOL)isActive { return _active; }
- (void)setBordered:(BOOL)bordered { _bordered = !!bordered; self.needsDisplay = YES; }
- (void)setSupportsAlpha:(BOOL)supportsAlpha {
    _supportsAlpha = !!supportsAlpha;
    if (_active) NSColorPanel.sharedColorPanel.showsAlpha = _supportsAlpha;
}
- (void)setColorWellStyle:(NSColorWellStyle)style {
    if (style < NSColorWellStyleDefault || style > NSColorWellStyleExpanded) return;
    _colorWellStyle = style;
    self.needsDisplay = YES;
}
- (void)activate:(BOOL)exclusive {
    if (!self.enabled) return;
    if (!activeWells) activeWells = [NSMutableSet new];
    if (exclusive) {
        for (NSValue *value in activeWells.allObjects) {
            NSColorWell *well = value.pointerValue;
            if (well != self) [well deactivate];
        }
    }
    NSColorPanel *panel = NSColorPanel.sharedColorPanel;
    switchingWells = YES;
    @try { panel.color = _color; panel.showsAlpha = _supportsAlpha; }
    @finally { switchingWells = NO; }
    if (!_active) {
        _active = YES;
        [activeWells addObject:[NSValue valueWithPointer:self]];
        NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
        [center addObserver:self selector:@selector(minePanelChanged:) name:NSColorPanelColorDidChangeNotification object:panel];
        [center addObserver:self selector:@selector(minePanelClosed:) name:NSWindowWillCloseNotification object:panel];
    }
    self.needsDisplay = YES;
    [panel makeKeyAndOrderFront:self];
}
- (void)deactivate {
    if (!_active) return;
    _active = NO;
    [activeWells removeObject:[NSValue valueWithPointer:self]];
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center removeObserver:self name:NSColorPanelColorDidChangeNotification object:NSColorPanel.sharedColorPanel];
    [center removeObserver:self name:NSWindowWillCloseNotification object:NSColorPanel.sharedColorPanel];
    self.needsDisplay = YES;
}
- (void)minePanelChanged:(NSNotification *)note {
    if (switchingWells) return;
    NSColor *color = [note.object color];
    if (!color || [_color isEqual:color]) return;
    [color retain]; [_color release]; _color = color;
    self.needsDisplay = YES;
    if (self.action) [self sendAction:self.action to:self.target];
}
- (void)minePanelClosed:(NSNotification *)note { [self deactivate]; }
- (void)takeColorFrom:(id)sender { if ([sender respondsToSelector:@selector(color)]) self.color = [sender color]; }
- (void)drawWellInside:(NSRect)rect {
    if (_color.alphaComponent < 1) {
        [NSColor.whiteColor setFill]; NSRectFill(rect);
        [[NSColor colorWithCalibratedWhite:.72 alpha:1] setFill];
        for (int y=0; y<ceil(rect.size.height/5); ++y)
            for (int x=y&1; x<ceil(rect.size.width/5); x+=2)
                NSRectFill(NSIntersectionRect(rect,NSMakeRect(rect.origin.x+x*5,rect.origin.y+y*5,5,5)));
    }
    [_color setFill]; NSRectFillUsingOperation(rect,NSCompositeSourceOver);
}
- (void)drawRect:(NSRect)dirty {
    NSRect bounds = self.bounds;
    CGFloat arrowWidth = _colorWellStyle == NSColorWellStyleExpanded ? 17 : 0;
    if (_bordered) {
        [(_active ? NSColor.selectedControlColor : NSColor.grayColor) setFill];
        [[NSBezierPath bezierPathWithRoundedRect:bounds xRadius:3 yRadius:3] fill];
    }
    NSRect inner = NSInsetRect(bounds,_bordered ? 2 : 0,_bordered ? 2 : 0);
    inner.size.width -= arrowWidth;
    [self drawWellInside:inner];
    if (arrowWidth) {
        NSRect arrow = NSMakeRect(NSMaxX(inner),NSMinY(bounds),arrowWidth,NSHeight(bounds));
        if (_image) [_image drawInRect:NSInsetRect(arrow,2,4)];
        else [[NSImage imageNamed:@"NSDescendingSortIndicator"] drawInRect:NSInsetRect(arrow,2,4)];
    }
}
- (void)mouseDown:(NSEvent *)event {
    if([self mineHandleIgnoredMultiClick:event])return;
    if (!self.enabled) return;
    NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
    if (_colorWellStyle == NSColorWellStyleExpanded && self.pulldownAction && point.x >= NSMaxX(self.bounds)-17)
        [self sendAction:self.pulldownAction to:self.target];
    else if (_active) [self deactivate];
    else [self activate:YES];
}
- (void)dealloc {
    if (_active) {
        [activeWells removeObject:[NSValue valueWithPointer:self]];
        [NSNotificationCenter.defaultCenter removeObserver:self];
    }
    [_image release]; [_color release]; [super dealloc];
}
@end
@implementation MinePanelColorPreview
- (void)setColor:(NSColor *)color { [color retain]; [_color release]; _color = color; self.needsDisplay = YES; }
- (void)drawRect:(NSRect)dirty {
    NSRect bounds = self.bounds;
    [NSColor.whiteColor setFill]; NSRectFill(bounds);
    [[NSColor colorWithCalibratedWhite:.76 alpha:1] setFill];
    for (int y=0; y<ceil(bounds.size.height/6); ++y)
        for (int x=y&1; x<ceil(bounds.size.width/6); x+=2)
            NSRectFill(NSIntersectionRect(bounds,NSMakeRect(x*6,y*6,6,6)));
    [_color setFill]; NSRectFillUsingOperation(bounds,NSCompositeSourceOver);
    [NSColor.grayColor setStroke]; NSFrameRect(bounds);
}
- (void)dealloc { [_color release]; [super dealloc]; }
@end

@implementation NSColorPanel {
    NSColor *_color;
    CGFloat _alpha;
    BOOL _showsAlpha, _continuous;
    __weak id _target;
    SEL _action;
    MinePanelColorPreview *_preview;
    NSSlider *_channels[4];
    NSTextField *_labels[4];
}
+ (NSColorPanel *)sharedColorPanel {
    static NSColorPanel *panel;
    @synchronized(self) {
        if (!panel) {
            panel = [[self alloc]
                initWithContentRect:NSMakeRect(0, 0, 284, 202)
                            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                              backing:NSBackingStoreBuffered
                                defer:YES];
            panel.releasedWhenClosed = NO;
            panel.title = @"Colors";
        }
        return panel;
    }
}
+ (NSColorPanel *)sharedColorPanelWithStyleMask:(NSWindowStyleMask)mask {
    NSColorPanel *panel = [self sharedColorPanel];
    panel.styleMask = mask | NSWindowStyleMaskTitled;
    return panel;
}
- (instancetype)initWithContentRect:(NSRect)contentRect
                          styleMask:(NSWindowStyleMask)style
                            backing:(NSBackingStoreType)backing
                              defer:(BOOL)defer {
    if ((self = [super initWithContentRect:contentRect styleMask:style backing:backing defer:defer])) {
        _color = [[NSColor whiteColor] retain];
        _alpha = 1;
        _preview = [[MinePanelColorPreview alloc] initWithFrame:NSMakeRect(14,14,256,40)];
        _preview.color = _color;
        _preview.autoresizingMask = NSViewWidthSizable;
        [self.contentView addSubview:_preview];
        NSArray *names = @[NSLocalizedString(@"Red",nil),NSLocalizedString(@"Green",nil),
                           NSLocalizedString(@"Blue",nil),NSLocalizedString(@"Opacity",nil)];
        for (NSUInteger i=0; i<4; ++i) {
            CGFloat y = 157-30*i;
            _labels[i] = [[NSTextField labelWithString:names[i]] retain];
            _labels[i].frame = NSMakeRect(14,y,72,22);
            _labels[i].autoresizingMask = NSViewMinYMargin;
            [self.contentView addSubview:_labels[i]];
            _channels[i] = [[NSSlider alloc] initWithFrame:NSMakeRect(90,y,180,22)];
            _channels[i].autoresizingMask = NSViewMinYMargin | NSViewWidthSizable;
            _channels[i].minValue = 0; _channels[i].maxValue = 1; _channels[i].doubleValue = 1;
            _channels[i].target = self; _channels[i].action = @selector(mineChannelChanged:);
            _channels[i].continuous = _continuous;
            [self.contentView addSubview:_channels[i]];
        }
        _labels[3].hidden = _channels[3].hidden = YES;
    }
    return self;
}
- (void)dealloc {
    [_color release];
    [_preview release];
    for (NSUInteger i=0;i<4;++i) { [_channels[i] release]; [_labels[i] release]; }
    [super dealloc];
}
- (NSColor *)color { return _color; }
- (void)mineChannelChanged:(NSSlider *)slider {
    self.color = [NSColor colorWithSRGBRed:_channels[0].doubleValue green:_channels[1].doubleValue
                 blue:_channels[2].doubleValue alpha:_showsAlpha ? _channels[3].doubleValue : 1];
}
- (void)setColor:(NSColor *)color {
    if (!color || ![color isKindOfClass:NSColor.class]) return;
    if (_color == color || [_color isEqual:color]) return;
    NSColor *previous = _color;
    _color = [color retain];
    [previous release];
    _alpha = color.alphaComponent;
    NSColor *rgb = [color colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    if (rgb) {
        _channels[0].doubleValue = rgb.redComponent; _channels[1].doubleValue = rgb.greenComponent;
        _channels[2].doubleValue = rgb.blueComponent; _channels[3].doubleValue = rgb.alphaComponent;
    }
    _preview.color = _color;
    [[NSNotificationCenter defaultCenter]
        postNotificationName:NSColorPanelColorDidChangeNotification object:self];
    if (_target && _action && [_target respondsToSelector:_action]) [_target performSelector:_action withObject:self];
}
- (CGFloat)alpha { return _alpha; }
- (void)setAlpha:(CGFloat)value {
    if (!isfinite(value)) return;
    NSColor *rgb = [_color colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    if (rgb) self.color = [NSColor colorWithSRGBRed:rgb.redComponent green:rgb.greenComponent
                                             blue:rgb.blueComponent alpha:fmax(0,fmin(1,value))];
}
- (BOOL)showsAlpha { return _showsAlpha; }
- (void)setShowsAlpha:(BOOL)flag { _showsAlpha = !!flag; _labels[3].hidden = _channels[3].hidden = !flag; }
- (BOOL)continuous { return _continuous; }
- (BOOL)isContinuous { return _continuous; }
- (void)setContinuous:(BOOL)flag {
    _continuous = !!flag;
    for (NSUInteger i=0;i<4;++i) _channels[i].continuous = _continuous;
}
- (id)target { return _target; }
- (void)setTarget:(id)target { _target = target; }
- (SEL)action { return _action; }
- (void)setAction:(SEL)action { _action = action; }
@end
