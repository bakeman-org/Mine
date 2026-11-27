/* SPDX-License-Identifier: MIT */
#import "../Foundation/FoundationPrivate.h"
#import "AppKitPrivate.h"
#import <CoreFoundation/CFUserNotification.h>
#include <math.h>
#import <objc/message.h>
#include <sys/param.h>
#include <stdarg.h>
#include <stdlib.h>

@interface MineUserAlert : NSAlert
@property BOOL hasNoButtons;
@property BOOL hasPlainStyle;
@end
// Alert actions use their own theme geometry. These values are independent
// public NSAlert/NSButton measurements, not changes to ordinary NSButton.
@interface MineAlertButtonCell : NSButtonCell @end
@implementation MineAlertButtonCell
- (instancetype)init {
    if((self=[super init])){self.controlSize=NSControlSizeLarge;self.font=[NSFont systemFontOfSize:13];}
    return self;
}
- (BOOL)mineGetThemeMetrics:(MineButtonMetrics *)metrics {
    if(!self.bordered || self.bezelStyle!=NSRoundedBezelStyle ||
       self.buttonType==NSButtonTypeSwitch || self.buttonType==NSButtonTypeRadio)return NO;
    NSUInteger size=self.controlSize<=NSControlSizeLarge ? self.controlSize : NSControlSizeRegular;
    const CGFloat heights[]={24,20,16,28},first[]={17,14,12,19},last[]={7,6,4,9},padding[]={28,24,20,32};
    *metrics=(MineButtonMetrics){NSEdgeInsetsZero,heights[size],first[size],last[size],padding[size],0};
    return YES;
}
@end
static NSAlert *legacyAlert(NSAlertStyle style,NSString *title,NSString *format,NSString *defaultButton,
                            NSString *alternateButton,NSString *otherButton,va_list arguments) {
    NSAlert *alert=[NSAlert alert];
    alert.alertStyle=style;
    NSBundle *bundle=[NSBundle bundleForClass:NSAlert.class];
    alert.messageText=title.length?title:[bundle localizedStringForKey:@"Alert" value:@"Alert" table:nil];
    alert.informativeText=[[[NSString alloc] initWithFormat:format?:@"" arguments:arguments] autorelease];
    NSString *main=defaultButton.length?defaultButton:[bundle localizedStringForKey:@"OK" value:@"OK" table:nil];
    [alert addButtonWithTitle:main].tag=NSAlertDefaultReturn;
    if(alternateButton)[alert addButtonWithTitle:alternateButton].tag=NSAlertAlternateReturn;
    if(otherButton)[alert addButtonWithTitle:otherButton].tag=NSAlertOtherReturn;
    return alert;
}
static int legacyResult(NSModalResponse result) {
    return result==NSAlertDefaultReturn || result==NSAlertAlternateReturn || result==NSAlertOtherReturn
        ? (int)result : NSAlertErrorReturn;
}
NSInteger NSRunCriticalAlertPanel(NSString *title,NSString *format,NSString *defaultButton,
                                 NSString *alternateButton,NSString *otherButton,...) {
    va_list args;
    va_start(args,otherButton);
    NSAlert *alert;
    @try { alert=legacyAlert(NSAlertStyleCritical,title,format,defaultButton,alternateButton,otherButton,args); }
    @finally { va_end(args); }
    return legacyResult([alert runModal]);
}
NSInteger NSRunAlertPanel(NSString *title,NSString *format,NSString *defaultButton,
                         NSString *alternateButton,NSString *otherButton,...) {
    va_list args;
    va_start(args,otherButton);
    NSAlert *alert;
    @try { alert=legacyAlert(NSAlertStyleWarning,title,format,defaultButton,alternateButton,otherButton,args); }
    @finally { va_end(args); }
    return legacyResult([alert runModal]);
}
void NSBeginAlertSheet(NSString *title,NSString *defaultButton,NSString *alternateButton,NSString *otherButton,
                       NSWindow *window,id delegate,SEL didEnd,SEL didDismiss,void *context,NSString *format,...) {
    va_list args;
    va_start(args,format);
    NSAlert *alert;
    @try { alert=legacyAlert(NSAlertStyleWarning,title,format,defaultButton,alternateButton,otherButton,args); }
    @finally { va_end(args); }
    if (!window) mineRaise(NSInvalidArgumentException,@"An alert sheet requires a window");
    [alert beginSheetModalForWindow:window completionHandler:^(NSModalResponse response) {
        typedef void (*Callback)(id,SEL,NSWindow *,int,void *);
        NSWindow *sheet=alert.window;
        int result=legacyResult(response);
        if (didEnd && [delegate respondsToSelector:didEnd]) ((Callback)objc_msgSend)(delegate,didEnd,sheet,result,context);
        if (didDismiss && [delegate respondsToSelector:didDismiss]) ((Callback)objc_msgSend)(delegate,didDismiss,sheet,result,context);
    }];
}
@interface MineAlertButton : NSButton @end
@implementation MineAlertButton
+ (Class)cellClass { return MineAlertButtonCell.class; }
@end
@interface MineAlertIcon : NSView
@property(retain) id image;
@property NSAlertStyle style;
@end
@implementation MineAlertIcon
- (void)drawRect:(NSRect)r {
    if ([_image respondsToSelector:@selector(drawInRect:)]) {
        ((void (*)(id, SEL, NSRect))objc_msgSend)(_image, @selector(drawInRect:), self.bounds);
        return;
    }
    NSRect icon = NSInsetRect(self.bounds, 2, 2);
    NSBezierPath *path;
    if (_style == NSAlertStyleWarning) {
        path = [NSBezierPath bezierPath];
        [path moveToPoint:NSMakePoint(NSMidX(icon), NSMaxY(icon))];
        [path lineToPoint:icon.origin];
        [path lineToPoint:NSMakePoint(NSMaxX(icon), NSMinY(icon))];
        [path closePath];
        [[NSColor colorWithSRGBRed:.95 green:.69 blue:.20 alpha:1] setFill];
    } else {
        path = [NSBezierPath bezierPathWithOvalInRect:icon];
        [(_style == NSAlertStyleCritical ? [NSColor colorWithSRGBRed:.72 green:.2 blue:.16 alpha:1]
                                         : [NSColor colorWithSRGBRed:.22
                                                               green:.42
                                                                blue:.68
                                                               alpha:1]) setFill];
    }
    [path fill];
    NSString *symbol = _style == NSAlertStyleInformational ? @"i" : @"!";
    NSDictionary *attrs = @{
        NSFontAttributeName : [NSFont boldSystemFontOfSize:NSHeight(icon) * .60],
        NSForegroundColorAttributeName : _style == NSAlertStyleWarning ? NSColor.blackColor
                                                                       : NSColor.whiteColor
    };
    NSSize text = [symbol sizeWithAttributes:attrs];
    [symbol drawAtPoint:NSMakePoint(NSMidX(icon) - text.width / 2, NSMidY(icon) - text.height / 2)
         withAttributes:attrs];
}
- (void)dealloc {
    [_image release];
    [super dealloc];
}
@end
static CGFloat labelHeight(NSString *text, NSFont *font, CGFloat width) {
    if (!text.length)
        return 0;
    CGFloat lines = 0;
    for (NSString *line in [text componentsSeparatedByString:@"\n"]) {
        CGFloat w = [line sizeWithAttributes:@{NSFontAttributeName : font}].width;
        lines += MAX(1, ceil(w / MAX(1, width)));
    }
    return lines * (font.ascender - font.descender + font.leading + 3);
}
/* Deprecated panel factories used by pre-10.10 bundles: build a regular alert
 * and hand back a retained object; NSReleaseAlertPanel balances that retain. */
NSAlert *NSGetAlertPanel(NSString *title, NSString *messageFormat,
                         NSString *defaultButton, NSString *alternateButton,
                         NSString *otherButton, ...) {
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = title ? title : @"";
    if (messageFormat) {
        va_list arguments;
        va_start(arguments, otherButton);
        NSString *text = [[NSString alloc] initWithFormat:messageFormat arguments:arguments];
        va_end(arguments);
        alert.informativeText = text;
        [text release];
    }
    if (defaultButton) [alert addButtonWithTitle:defaultButton];
    if (alternateButton) [alert addButtonWithTitle:alternateButton];
    if (otherButton) [alert addButtonWithTitle:otherButton];
    return alert;
}
void NSReleaseAlertPanel(NSAlert *panel) {
    [panel release];
}
@implementation NSAlert {
    NSMutableArray *_buttons;
    NSWindow *_window;
    NSButton *_suppression;
    NSTextField *_message, *_detail;
    MineAlertIcon *_imageView;
    NSView *_buttonStack;
    BOOL _presenting;
}
+ (instancetype)alert {
    return [[[self alloc] init] autorelease];
}
- (instancetype)init {
    if ((self = [super init])) {
        _buttons = [NSMutableArray new];
        _messageText = [@"" copy];
        _informativeText = [@"" copy];
        _alertStyle = NSAlertStyleWarning;
    }
    return self;
}
+ (instancetype)alertWithError:(NSError *)e {
    if (!e)
        mineRaise(NSInvalidArgumentException, @"An alert needs an error");
    NSAlert *a = [self alert];
    a.messageText = e.localizedDescription;
    NSArray *descriptions =
        @[ e.localizedFailureReason ?: @"", e.localizedRecoverySuggestion ?: @"" ];
    NSMutableArray *parts = [NSMutableArray array];
    for (NSString *p in descriptions)
        if (p.length)
            [parts addObject:p];
    a.informativeText = [parts componentsJoinedByString:@"\n"];
    for (NSString *title in e.localizedRecoveryOptions)
        [a addButtonWithTitle:title];
    return a;
}
+ (instancetype)alertWithMessageText:(NSString *)message defaultButton:(NSString *)defaultTitle
    alternateButton:(NSString *)alternateTitle otherButton:(NSString *)otherTitle
    informativeTextWithFormat:(NSString *)format, ... {
    NSAlert *alert=[self alert];alert.messageText=message ?: @"";
    va_list args;va_start(args,format);
    @try { alert.informativeText=[[[NSString alloc] initWithFormat:format ?: @"" arguments:args] autorelease]; }
    @finally { va_end(args); }
    [alert addButtonWithTitle:defaultTitle ?: @"OK"].tag=NSAlertDefaultReturn;
    if(alternateTitle)[alert addButtonWithTitle:alternateTitle].tag=NSAlertAlternateReturn;
    if(otherTitle)[alert addButtonWithTitle:otherTitle].tag=NSAlertOtherReturn;
    return alert;
}
- (NSButton *)addButtonWithTitle:(NSString *)title {
    NSButton *b = [MineAlertButton buttonWithTitle:title ?: @"" target:self action:@selector(mineChoose:)];
    b.tag = NSAlertFirstButtonReturn + _buttons.count;
    if (!_buttons.count)
        b.keyEquivalent = @"\r";
    else if ([title caseInsensitiveCompare:@"Cancel"] == NSOrderedSame)
        b.keyEquivalent = @"\033";
    b.keyEquivalentModifierMask = 0;
    [_buttons addObject:b];
    if (_presenting)
        [self layout];
    return b;
}
- (void)setMessageText:(NSString *)text {
    NSString *next = [(text ?: @"") copy];
    [_messageText release];
    _messageText = next;
    if (_presenting)
        [self layout];
}
- (void)setInformativeText:(NSString *)text {
    NSString *next = [(text ?: @"") copy];
    [_informativeText release];
    _informativeText = next;
    if (_presenting)
        [self layout];
}
- (void)setAlertStyle:(NSAlertStyle)style {
    _alertStyle = style;
    if (_presenting)
        [self layout];
}
- (void)setShowsSuppressionButton:(BOOL)show {
    _showsSuppressionButton = show;
    if (_presenting)
        [self layout];
}
- (void)setAccessoryView:(NSView *)view {
    [view retain];
    [_accessoryView release];
    _accessoryView = view;
    if (_presenting)
        [self layout];
}
- (void)setIcon:(NSImage *)image {
    [(id)image retain];
    [(id)_icon release];
    _icon = image;
    if (_presenting)
        [self layout];
}
- (NSArray *)buttons {
    return [[_buttons copy] autorelease];
}
- (NSButton *)suppressionButton {
    if (!_suppression)
        _suppression = [[NSButton checkboxWithTitle:@"Do not show this message again"
                                             target:nil
                                             action:NULL] retain];
    return _suppression;
}
- (void)mineChoose:(NSButton *)b {
    NSWindow *parent = _window.sheetParent;
    if (parent)
        [parent endSheet:_window returnCode:b.tag];
    else if (NSApp.modalWindow == _window)
        [NSApp stopModalWithCode:b.tag];
}
- (void)layout {
    if (!_window) {
        _window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 390, 150)
                                              styleMask:NSWindowStyleMaskTitled
                                                backing:NSBackingStoreBuffered
                                                  defer:YES];
        _window.releasedWhenClosed = NO;
        _message = [[NSTextField wrappingLabelWithString:@""] retain];
        _message.font = [NSFont boldSystemFontOfSize:14];
        _detail = [[NSTextField wrappingLabelWithString:@""] retain];
        _detail.font = [NSFont systemFontOfSize:13];
        _imageView = [MineAlertIcon new];
    }
    if (!_buttons.count && ![self mineHidesButtons])
        [self addButtonWithTitle:@"OK"];
    _message.stringValue = _messageText ?: @"";
    _detail.stringValue = _informativeText ?: @"";
    _window.title = _messageText ?: @"";
    // A shared action area gives short labels equal columns. If any label
    // does not fit a column, place the original actions in full-width rows.
    // Preserve each caller-supplied font while normalizing the alert theme size.
    CGFloat margin=16,gap=8,rowGap=6,maxButtonWidth=0,buttonHeight=0;
    for(NSButton *button in _buttons) {
        button.controlSize=NSControlSizeLarge;
        NSSize size=button.cell.cellSize;
        maxButtonWidth=MAX(maxButtonWidth,size.width);buttonHeight=MAX(buttonHeight,size.height);
    }
    CGFloat width=MAX(260,MAX(maxButtonWidth+2*margin,NSWidth(_accessoryView.frame)+2*margin));
    CGFloat textWidth=width-2*margin;
    NSUInteger count=_buttons.count;
    CGFloat columnWidth=count?(textWidth-gap*(count-1))/count:0;
    BOOL horizontal=columnWidth>=maxButtonWidth;
    CGFloat footerHeight=count?(horizontal?buttonHeight:count*buttonHeight+(count-1)*rowGap):0;
    if(!_buttonStack)_buttonStack=[NSView new];
    _buttonStack.frame=NSMakeRect(margin,margin,textWidth,footerHeight);
    _buttonStack.subviews=_buttons;
    for(NSUInteger index=0;index<count;index++) {
        NSButton *button=_buttons[index];
        button.frame=horizontal ? NSMakeRect(textWidth-(index+1)*columnWidth-index*gap,0,columnWidth,buttonHeight)
                                : NSMakeRect(0,(count-index-1)*(buttonHeight+rowGap),textWidth,buttonHeight);
    }
    NSMutableArray *views=[NSMutableArray arrayWithObject:_buttonStack];
    CGFloat y=margin+footerHeight+16;
    if(_showsSuppressionButton) {
        NSButton *button=self.suppressionButton;
        button.frame=NSMakeRect(margin,y,textWidth,24);[views addObject:button];y+=32;
    }
    if(_accessoryView) {
        [_accessoryView setFrameOrigin:NSMakePoint(margin,y)];[views addObject:_accessoryView];
        y+=NSHeight(_accessoryView.frame)+10;
    }
    CGFloat messageHeight=labelHeight(_messageText,_message.font,textWidth),
            detailHeight=labelHeight(_informativeText,_detail.font,textWidth);
    if(detailHeight) {
        _detail.frame=NSMakeRect(margin,y,textWidth,detailHeight);[views addObject:_detail];y+=detailHeight+8;
    }
    _message.frame=NSMakeRect(margin,y,textWidth,messageHeight);[views addObject:_message];y+=messageHeight+margin;
    if (![self mineHidesDefaultIcon] || _icon) {
        _imageView.frame=NSMakeRect((width-48)/2,y,48,48);_imageView.image=(id)_icon;_imageView.style=_alertStyle;
        [views addObject:_imageView];y+=48+margin;
    }
    [_window setContentSize:NSMakeSize(width,y)];_window.contentView.subviews=views;
    _window.initialFirstResponder = _buttons.firstObject;
}
- (NSWindow *)window {
    [self layout];
    return _window;
}
- (BOOL)mineHidesButtons { return NO; }
- (BOOL)mineHidesDefaultIcon { return NO; }
- (void)minePrepare {
    if (_presenting)
        mineRaise(NSInternalInconsistencyException, @"Alert is already presented");
    [self layout];
    _presenting = YES;
}
- (NSModalResponse)runModal {
    [self minePrepare];
    @try {
        return [NSApplication.sharedApplication runModalForWindow:_window];
    } @finally {
        [_window orderOut:nil];
        _presenting = NO;
    }
}
- (void)beginSheetModalForWindow:(NSWindow *)parent
               completionHandler:(void (^)(NSModalResponse))handler {
    if (!parent)
        mineRaise(NSInvalidArgumentException, @"A sheet alert needs a document window");
    [self minePrepare];
    @try {
        [parent beginSheet:_window
            completionHandler:^(NSModalResponse code) {
              self->_presenting = NO;
              if (handler)
                  handler(code);
            }];
    } @catch (id ex) {
        _presenting = NO;
        @throw;
    }
}
- (void)dealloc {
    [_window release];
    [_buttons release];
    [_message release];
    [_detail release];
    [_messageText release];
    [_informativeText release];
    [_suppression release];
    [(id)_icon release];
    [_accessoryView release];
    [_imageView release];
    [_buttonStack release];
    [super dealloc];
}
@end

@implementation MineUserAlert
- (BOOL)mineHidesButtons { return self.hasNoButtons; }
- (BOOL)mineHidesDefaultIcon { return self.hasPlainStyle; }
@end

static NSString *alertLocalized(NSBundle *bundle, NSString *text) {
    return bundle && text.length ? [bundle localizedStringForKey:text value:text table:nil] : text;
}

SInt32 mine_appkit_display_user_alert(CFTimeInterval timeout, CFOptionFlags flags,
    NSURL *icon, NSURL *localization, NSString *header, NSString *message, NSString *defaultTitle,
    NSString *alternateTitle, NSString *otherTitle, CFOptionFlags *response) {
    __block SInt32 status = 0;
    __block CFOptionFlags button = kCFUserNotificationCancelResponse;
    void (^show)(void) = ^{
        @autoreleasepool {
            if (mine_window_display_fd() < 0 && !getenv("WAYLAND_DISPLAY") && !getenv("WAYLAND_SOCKET")) {
                status = -4;
                return;
            }
            MineUserAlert *alert = [MineUserAlert alert];
            NSBundle *strings = localization ? [NSBundle bundleWithURL:localization] : nil;
            alert.messageText = alertLocalized(strings, header);
            alert.informativeText = alertLocalized(strings, message);
            switch (flags & 3) {
            case kCFUserNotificationStopAlertLevel: alert.alertStyle = NSAlertStyleCritical; break;
            case kCFUserNotificationCautionAlertLevel: alert.alertStyle = NSAlertStyleWarning; break;
            default: alert.alertStyle = NSAlertStyleInformational; break;
            }
            alert.hasPlainStyle = (flags & 3) == kCFUserNotificationPlainAlertLevel;
            alert.hasNoButtons = (flags & kCFUserNotificationNoDefaultButtonFlag) != 0;
            if (icon) alert.icon = [[[NSImage alloc] initWithContentsOfURL:icon] autorelease];
            if (!alert.hasNoButtons) {
                [alert addButtonWithTitle:alertLocalized(strings, defaultTitle ?: @"OK")].tag = NSAlertFirstButtonReturn;
                if (alternateTitle)
                    [alert addButtonWithTitle:alertLocalized(strings, alternateTitle)].tag = NSAlertSecondButtonReturn;
                if (otherTitle)
                    [alert addButtonWithTitle:alertLocalized(strings, otherTitle)].tag = NSAlertThirdButtonReturn;
            }
            NSApplication *app = [NSApplication sharedApplication];
            NSWindow *window = alert.window;
            NSTimer *timer = nil;
            if (timeout > 0) {
                timer = [NSTimer timerWithTimeInterval:timeout repeats:NO block:^(NSTimer *elapsed) {
                    if (app.modalWindow == window) [app abortModal];
                    else [window close]; // The alert can be underneath another modal session.
                }];
                [NSRunLoop.mainRunLoop addTimer:timer forMode:NSModalPanelRunLoopMode];
            }
            @try {
                NSModalResponse result = [alert runModal];
                if (result >= NSAlertFirstButtonReturn && result <= NSAlertThirdButtonReturn)
                    button = (CFOptionFlags)(result - NSAlertFirstButtonReturn);
            } @finally {
                [timer invalidate];
            }
        }
    };
    if (NSThread.isMainThread) show();
    else {
        NSBlockOperation *operation = [NSBlockOperation blockOperationWithBlock:show];
        [operation performSelectorOnMainThread:@selector(start) withObject:nil waitUntilDone:YES
                                         modes:@[NSRunLoopCommonModes]];
    }
    if (response) *response = button;
    return status;
}
@implementation NSResponder (NSErrorPresentation)
- (BOOL)presentError:(NSError *)e {
    NSModalResponse response = [[NSAlert alertWithError:e] runModal];
    id recovery = e.userInfo[@"NSRecoveryAttempter"];
    SEL s = @selector(attemptRecoveryFromError:optionIndex:);
    if (response < NSAlertFirstButtonReturn || ![recovery respondsToSelector:s])
        return NO;
    return ((BOOL (*)(id, SEL, id, NSUInteger))objc_msgSend)(
        recovery, s, e, (NSUInteger)(response - NSAlertFirstButtonReturn));
}
@end
