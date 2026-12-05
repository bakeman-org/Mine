/* SPDX-License-Identifier: MIT */
#import "../Foundation/FoundationPrivate.h"
#import "AppKitPrivate.h"
#import <AppKit/NSColorSpace.h>
#import <QuartzCore/CAAnimation.h>
@interface NSWindow (MineTrackingDispatch)
- (BOOL)mineDispatchTrackingEvent:(NSEvent *)event ordinaryRecipient:(id)recipient;
@end
@interface NSWindow (MineWindowChrome)
- (CGFloat)mineToolbarTitlebarOverlap;
- (BOOL)mineUsesContentTitlebar;
- (void)mineScheduleOcclusionChange;
@end
extern void mineDraggingWindowClosed(NSWindow *window);
extern void mineDrawActiveDragPreview(NSWindow *window,NSGraphicsContext *context);
extern void mineResetPressureConfiguration(void);
#import "TitlebarAccessoryPrivate.h"
#import "MineCanvas.h"
#import "../CoreGraphics/MineImageInternal.h"
#import "../CoreGraphics/MineProjective.h"
#import <CoreGraphics/CGWindow.h>
#import <CoreText/CoreText.h>
#import "MineMenuSession.h"
#import "MineGestures.h"
#include <string.h>
#include <execinfo.h>
#import "MineTextEditing.h"
#include <limits.h>
#include <float.h>
#include <math.h>
#include <stdlib.h>
#include <stdio.h>
#include <time.h>
#include <sys/param.h>
#include <mine/ui_window_abi.h>

NSNotificationName const NSWindowWillCloseNotification = @"NSWindowWillCloseNotification";
NSNotificationName const NSWindowDidUpdateNotification = @"NSWindowDidUpdateNotification";
NSNotificationName const NSWindowDidResizeNotification = @"NSWindowDidResizeNotification";
NSNotificationName const NSWindowDidMoveNotification = @"NSWindowDidMoveNotification";
NSNotificationName const NSWindowDidBecomeKeyNotification = @"NSWindowDidBecomeKeyNotification";
NSNotificationName const NSWindowDidResignKeyNotification = @"NSWindowDidResignKeyNotification";
NSNotificationName const NSWindowDidBecomeMainNotification = @"NSWindowDidBecomeMainNotification";
NSNotificationName const NSWindowDidResignMainNotification = @"NSWindowDidResignMainNotification";
NSNotificationName const NSWindowWillMoveNotification = @"NSWindowWillMoveNotification";
NSNotificationName const NSWindowWillBeginSheetNotification = @"NSWindowWillBeginSheetNotification";
NSNotificationName const NSWindowDidEndSheetNotification = @"NSWindowDidEndSheetNotification";
NSNotificationName const NSWindowDidChangeOcclusionStateNotification = @"NSWindowDidChangeOcclusionStateNotification";
NSNotificationName const NSWindowWillEnterFullScreenNotification=@"NSWindowWillEnterFullScreenNotification";
NSNotificationName const NSWindowDidEnterFullScreenNotification=@"NSWindowDidEnterFullScreenNotification";
NSNotificationName const NSWindowWillExitFullScreenNotification=@"NSWindowWillExitFullScreenNotification";
NSNotificationName const NSWindowDidExitFullScreenNotification=@"NSWindowDidExitFullScreenNotification";
NSNotificationName const NSWindowDidMiniaturizeNotification=@"NSWindowDidMiniaturizeNotification";
NSNotificationName const NSWindowDidDeminiaturizeNotification=@"NSWindowDidDeminiaturizeNotification";
static NSInteger numberSource;
static NSMutableDictionary *frameNames;
static NSPoint lastPointerOnScreen;
static BOOL havePointerLocation;
static NSInteger lastPointerPressWindow;
static double lastPointerPressTime;
static unsigned long traceDraggedEvents;
static NSInteger traceDragWindow;
static double traceDragStarted;
static BOOL automaticWindowTabbing = YES;
NSPoint mineAppKitMouseLocation(void) {
    @synchronized(NSWindow.class) {
        return havePointerLocation ? lastPointerOnScreen : NSZeroPoint;
    }
}
static NSString *frameKey(NSString *name) { return [@"NSWindow Frame " stringByAppendingString:name]; }
static BOOL parseFrame(NSString *descriptor,NSRect *frame) {
    if(![descriptor isKindOfClass:NSString.class])return NO;
    const char *cursor=descriptor.UTF8String;double values[8];unsigned count=0;
    while(*cursor) {
        while(*cursor==' ' || *cursor=='\t' || *cursor=='\n' || *cursor=='\r')++cursor;
        if(!*cursor)break;
        if(count==8)return NO;
        char *end;double value=strtod(cursor,&end);
        if(end==cursor || !isfinite(value))return NO;
        values[count++]=value;cursor=end;
    }
    if((count!=4 && count!=8) || values[2]<=0 || values[3]<=0)return NO;
    *frame=NSMakeRect(values[0],values[1],values[2],values[3]);return YES;
}
static NSSize pixelSize(NSSize s) {
    if (!isfinite(s.width) || !isfinite(s.height) || s.width <= 0 || s.height <= 0 ||
        ceil(s.width) * ceil(s.height) > INT_MAX / 4)
        mineRaise(NSInvalidArgumentException, @"Window dimensions exceed the drawable area");
    return NSMakeSize(ceil(s.width), ceil(s.height));
}
static BOOL emptyWindowSize(NSSize size) {
    return isfinite(size.width)&&isfinite(size.height)&&size.width>=0&&size.height>=0&&
        (size.width==0||size.height==0);
}
// A legal empty AppKit window has no pixel drawable. Its protocol role still
// uses positive dimensions, retaining ordering/attachment until a later size
// supplies content. This helper never allocates that placeholder rectangle.
static NSSize windowSurfaceSize(NSSize size) {
    return pixelSize(emptyWindowSize(size)?NSMakeSize(MAX(1,size.width),MAX(1,size.height)):size);
}
static double monotonicSeconds(void) {
    return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e9;
}
typedef struct {
    MineProjective unitFromScreen,sourceFromScreen;
    NSRect screenBounds;
    BOOL active;
} MineWindowWarp;

static NSPoint quartzWindowOrigin(NSRect frame) {
    CGRect screen=CGDisplayBounds(CGMainDisplayID());
    return NSMakePoint(frame.origin.x,screen.size.height-NSMaxY(frame));
}

static uint32_t warpSample(const uint32_t *pixels,NSUInteger width,NSUInteger height,double x,double y) {
    x=MIN(width-1,MAX(0,x-.5));y=MIN(height-1,MAX(0,y-.5));
    NSUInteger ix=(NSUInteger)x,iy=(NSUInteger)y;
    NSUInteger right=MIN(ix+1,width-1),bottom=MIN(iy+1,height-1);
    unsigned wx=(unsigned)((x-ix)*256+.5),wy=(unsigned)((y-iy)*256+.5);
    return mineMixPixels(mineMixPixels(pixels[iy*width+ix],pixels[iy*width+right],wx),
                         mineMixPixels(pixels[bottom*width+ix],pixels[bottom*width+right],wx),wy);
}

static void warpBitmap(MineWindowWarp warp,NSRect frame,unsigned scale,const uint32_t *source,
                       uint32_t *output,NSUInteger width,NSUInteger height) {
    memset(output,0,width*height*sizeof(*output));
    NSPoint origin=quartzWindowOrigin(frame);
    NSRect clipped=NSOffsetRect(warp.screenBounds,-origin.x,-origin.y);
    clipped=NSIntersectionRect(clipped,NSMakeRect(0,0,(double)width/scale,(double)height/scale));
    if (NSIsEmptyRect(clipped)) return;
    NSUInteger left=(NSUInteger)floor(NSMinX(clipped)*scale),top=(NSUInteger)floor(NSMinY(clipped)*scale);
    NSUInteger right=MIN(width,(NSUInteger)ceil(NSMaxX(clipped)*scale));
    NSUInteger bottom=MIN(height,(NSUInteger)ceil(NSMaxY(clipped)*scale));
    const double (*unit)[3]=warp.unitFromScreen.v;
    double step=1.0/scale;
    for (NSUInteger y=top;y<bottom;++y) {
        double gy=origin.y+(y+.5)*step;
        for (NSUInteger x=left;x<right;++x) {
            double gx=origin.x+(x+.5)*step;
            double w=unit[2][0]*gx+unit[2][1]*gy+unit[2][2];
            double u=unit[0][0]*gx+unit[0][1]*gy+unit[0][2];
            double v=unit[1][0]*gx+unit[1][1]*gy+unit[1][2];
            if (w<=0 || u<0 || v<0 || u>w || v>w) continue;
            if (!mineProjectivePoint(warp.sourceFromScreen,&gx,&gy)) continue;
            gx*=scale;gy*=scale;
            if (gx>=0 && gy>=0 && gx<width && gy<height)
                output[y*width+x]=warpSample(source,width,height,gx,gy);
        }
    }
}
@interface MineWindowButton : NSButton
@end
@implementation MineWindowButton
- (BOOL)acceptsFirstResponder { return NO; }
- (void)drawRect:(NSRect)dirty {
    BOOL active=self.enabled && self.window.keyWindow;
    NSColor *color=active
        ? (self.tag==NSWindowCloseButton ? [NSColor colorWithSRGBRed:1 green:.37 blue:.34 alpha:1]
           : self.tag==NSWindowMiniaturizeButton ? [NSColor colorWithSRGBRed:1 green:.74 blue:.18 alpha:1]
           : [NSColor colorWithSRGBRed:.16 green:.79 blue:.26 alpha:1])
        : [NSColor colorWithCalibratedWhite:.78 alpha:1];
    NSRect circle=NSInsetRect(self.bounds,1.5,1.5);
    NSBezierPath *path=[NSBezierPath bezierPathWithOvalInRect:circle];
    [color setFill];[path fill];
    [[NSColor colorWithCalibratedWhite:0 alpha:active ? .18 : .12] setStroke];
    path.lineWidth=.5;[path stroke];
    if(self.cell.highlighted && self.enabled) {
        NSBezierPath *mark=[NSBezierPath bezierPath];mark.lineWidth=1.2;
        CGFloat x=NSMidX(self.bounds),y=NSMidY(self.bounds);
        if(self.tag==NSWindowCloseButton) {
            [mark moveToPoint:NSMakePoint(x-2.5,y-2.5)];[mark lineToPoint:NSMakePoint(x+2.5,y+2.5)];
            [mark moveToPoint:NSMakePoint(x-2.5,y+2.5)];[mark lineToPoint:NSMakePoint(x+2.5,y-2.5)];
        } else {
            [mark moveToPoint:NSMakePoint(x-3,y)];[mark lineToPoint:NSMakePoint(x+3,y)];
            if(self.tag==NSWindowZoomButton){[mark moveToPoint:NSMakePoint(x,y-3)];[mark lineToPoint:NSMakePoint(x,y+3)];}
        }
        [[NSColor colorWithCalibratedWhite:0 alpha:.65] setStroke];[mark stroke];
    } else if (self.tag == NSWindowCloseButton && self.window.documentEdited) {
        NSRect dot = NSMakeRect(NSMidX(self.bounds) - 2, NSMidY(self.bounds) - 2, 4, 4);
        [[NSColor colorWithCalibratedWhite:0 alpha:.65] setFill];
        [[NSBezierPath bezierPathWithOvalInRect:dot] fill];
    }
}
@end
@interface MineWindowMenusButton : NSButton
+ (CGFloat)preferredWidth;
@end
@implementation MineWindowMenusButton
+ (CGFloat)preferredWidth {
    NSDictionary *attributes=@{NSFontAttributeName:[NSFont menuFontOfSize:12]};
    return MAX(60,ceil([@"Menus" sizeWithAttributes:attributes].width)+22);
}
- (BOOL)acceptsFirstResponder{return NO;}
- (void)drawRect:(NSRect)dirty {
 NSFont *font=[NSFont menuFontOfSize:12];NSDictionary *a=@{NSFontAttributeName:font,NSForegroundColorAttributeName:self.enabled?NSColor.controlTextColor:NSColor.disabledControlTextColor};NSSize s=[@"Menus" sizeWithAttributes:a];
 CGFloat textWidth=MAX(0,NSWidth(self.bounds)-22);
 if(s.width<=textWidth)[@"Menus" drawAtPoint:NSMakePoint(4,(NSHeight(self.bounds)-s.height)/2) withAttributes:a];
 NSBezierPath *p=[NSBezierPath bezierPath];CGFloat x=NSWidth(self.bounds)-8,y=NSMidY(self.bounds);[p moveToPoint:NSMakePoint(x-3,y+1.5)];[p lineToPoint:NSMakePoint(x,y-1.5)];[p lineToPoint:NSMakePoint(x+3,y+1.5)];p.lineWidth=1;[(self.enabled?NSColor.controlTextColor:NSColor.disabledControlTextColor) setStroke];[p stroke];
}
- (void)mouseDown:(NSEvent *)event {
    if([self mineHandleIgnoredMultiClick:event])return;if(self.enabled)mineMenuBeginMainMenu(self.window,[self convertRect:self.bounds toView:nil],event);}
@end
@interface MineWindowTitlebar : NSView
@end
@implementation MineWindowTitlebar
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (void)drawRect:(NSRect)dirty {
    CGFloat overlap=[self.window mineToolbarTitlebarOverlap];
    if(!self.window.titlebarAppearsTransparent && overlap<NSHeight(self.bounds)) {
        NSRect background=self.bounds;
        background.size.height-=overlap;
        [NSColor.windowBackgroundColor setFill];NSRectFill(background);
        [NSColor.separatorColor setFill];[[NSBezierPath bezierPathWithRect:NSMakeRect(0,0,NSWidth(self.bounds),.5)] fill];
    }
    if(self.window.titleVisibility==NSWindowTitleHidden)return;
    NSFont *font=[NSFont titleBarFontOfSize:13];
    NSTextFieldCell *title=[[[NSTextFieldCell alloc] initTextCell:self.window.title ?: @""] autorelease];
    title.font=font;
    title.textColor=self.window.keyWindow ? NSColor.controlTextColor : NSColor.secondaryLabelColor;
    title.bezeled=NO;title.bordered=NO;title.drawsBackground=NO;
    title.usesSingleLineMode=YES;title.wraps=NO;
    title.alignment=NSTextAlignmentCenter;title.lineBreakMode=NSLineBreakByTruncatingMiddle;
    NSRect rect=[self.window mineTitlebarTextFrameWithHeight:NSHeight(self.bounds)];
    [title drawWithFrame:rect inView:self];
}
- (NSView *)hitTest:(NSPoint)point {
    NSView *hit=[super hitTest:point];
    CGFloat overlap=[self.window mineToolbarTitlebarOverlap];
    if(hit==self&&([self.window mineUsesContentTitlebar]||
       (overlap>0&&point.y>=NSMaxY(self.frame)-overlap)))return nil;
    return hit;
}
- (void)mouseDown:(NSEvent *)event {
    if(event.clickCount==2)[self.window performZoom:self];
    else [self.window performWindowDragWithEvent:event];
}
@end
@interface MineTitlebarAccessoryRoot : NSView @end
@implementation MineTitlebarAccessoryRoot
- (NSView *)hitTest:(NSPoint)point { NSView *hit=[super hitTest:point];return hit==self?nil:hit; }
@end
@implementation NSWindow {
    Class _restorationClass;
    NSInteger _number;
    NSRect _frame;
    NSSize _minimumFrameSize,_minimumContentSize;
    NSSize _maximumFrameSize,_maximumContentSize;
    NSSize _resizeIncrements;
    NSSize _aspectRatio, _contentAspectRatio;
    BOOL _hasFrameMinimum,_hasContentMinimum,_hasContentMaximum;
    BOOL _hiddenOnDeactivate,_applicationWantsVisible,_applicationWantsMain;
    NSWindowStyleMask _style;
    NSString *_title;
    BOOL _documentEdited;
    NSURL *_representedURL;
    NSView *_content;
    NSToolbar *_toolbar;
    NSView *_toolbarView;
    CGFloat _layoutToolbarHeight, _toolbarFrameContribution;
    MineWindowTitlebar *_titlebarView;
    NSView *_titlebarAccessoryRoot, *_titlebarAccessorySideRoot;
    NSArray *_titlebarAccessories;
    BOOL _titlebarAppearsTransparent, _layingOutTitlebarAccessories;
    NSWindowTitleVisibility _titleVisibility;
    NSTitlebarSeparatorStyle _titlebarSeparatorStyle;
    NSWindowAnimationBehavior _animationBehavior;
    NSViewController *_contentController;
    NSButtonCell *_defaultButtonCell;
    BOOL _defaultButtonKeyEquivalentDisabled;
    __weak NSWindowController *_controller;
    NSColor *_background;
    NSColorSpace *_colorSpace;
    int _backingScale;
    __weak NSWindow *_hostTransientParent,*_childParent;
    NSMutableArray *_childWindows;
    NSWindowOrderingMode _childPlacement;
    BOOL _hostOrdinaryChild,_hidingWithParent,_positioningChildWindows,_movingChildWindows;
    BOOL _childHostPlacementValid;
    __weak NSWindow *_childHostParent,*_childHostSibling;
    NSPoint _childHostPosition;
    NSWindowOrderingMode _childHostOrder;
    __weak NSResponder *_first;
    __weak NSResponder *_resigning;
    NSTextView *_fieldEditor, *_secureEditor;
    __weak NSView *_initial;
    __weak id<NSWindowDelegate> _delegate;
    BOOL _visible, _releaseOnClose, _oneShot, _closed, _dirty, _displaying, _updatingToolbar;
    BOOL _mineSubmittedFrame, _displayInvalidatedOnly, _damageKnown;
    NSUInteger _retainedWidth, _retainedHeight;
    NSRect _damage;
    NSUInteger _submittedBytes;
    BOOL _restorable, _explicitRestorable, _excludedFromWindowsMenu;
    BOOL _hasFullscreenRequest,_requestedFullscreen,_miniaturized,_miniaturizing;
    BOOL _inLiveResize;
    BOOL _allowsApplicationTerminationWhenModal;
    BOOL _autorecalculatesKeyViewLoop, _keyViewLoopDirty;
    NSSelectionDirection _keyViewSelectionDirection;
    NSString *_frameAutosaveName;
    NSUInteger _pressed;
    __weak NSView *_captured[3];
    MineGestureSequence *_gestureSequences[3];
    __weak NSButton *_hoveredButton;
    __weak NSView *_toolTipView;
    NSTimer *_toolTipTimer;
    NSPoint _toolTipPoint;
    NSString *_visibleToolTip;
    uint64_t _gpuUI;
    BOOL _gpuUIUnavailable;
    BOOL _gpuUIOffscreen, _gpuOffscreenUnavailable;
    MineWindowWarp _windowWarp;
    double _lastClickTime[3];
    NSPoint _lastClickPoint[3];
    NSInteger _clicks[3], _eventNumber;
    NSWindowOcclusionState _mineReportedOcclusionState;
    BOOL _mineOcclusionNotificationScheduled;
}
+ (BOOL)allowsAutomaticWindowTabbing {
    @synchronized(NSWindow.class) { return automaticWindowTabbing; }
}
+ (void)setAllowsAutomaticWindowTabbing:(BOOL)allowed {
    @synchronized(NSWindow.class) { automaticWindowTabbing = allowed; }
}
- (int)mineResolvedBackingScale {
    int scale = _visible ? mine_window_backing_scale(_number) : 0;
    return scale ?: (int)(self.screen.backingScaleFactor ?: 1);
}
- (CGFloat)backingScaleFactor {
    int cached = __atomic_load_n(&_backingScale, __ATOMIC_ACQUIRE);
    if (cached) return cached;
    int scale = [self mineResolvedBackingScale];
    return __atomic_compare_exchange_n(&_backingScale, &cached, scale, NO, __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE)
        ? scale : cached;
}
- (void)minePublishBackingChangeFromScale:(CGFloat)previousScale colorSpace:(NSColorSpace *)previousColor
                            colorChanged:(BOOL)colorChanged {
    [_content mineBackingPropertiesChanged:colorChanged];
    [_toolbarView mineBackingPropertiesChanged:colorChanged];
    [_titlebarView mineBackingPropertiesChanged:colorChanged];
    [_titlebarAccessoryRoot mineBackingPropertiesChanged:colorChanged];
    [self setViewsNeedDisplay:YES];
    NSMutableDictionary *previous = [NSMutableDictionary dictionaryWithObject:@(previousScale)
        forKey:NSBackingPropertyOldScaleFactorKey];
    if (previousColor) previous[NSBackingPropertyOldColorSpaceKey] = previousColor;
    [NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidChangeBackingPropertiesNotification
                                                       object:self userInfo:previous];
}
- (void)mineRefreshBackingScale {
    CGFloat previous = self.backingScaleFactor;
    int scale = [self mineResolvedBackingScale];
    __atomic_store_n(&_backingScale, scale, __ATOMIC_RELEASE);
    if (self.backingScaleFactor != previous)
        [self minePublishBackingChangeFromScale:previous colorSpace:self.colorSpace colorChanged:NO];
}
- (NSColorSpace *)colorSpace { return _colorSpace ?: self.screen.colorSpace; }
- (void)setColorSpace:(NSColorSpace *)space {
    if (_colorSpace == space) return;
    NSColorSpace *previous = [[self.colorSpace retain] autorelease];
    [space retain];
    [_colorSpace release];
    _colorSpace = space;
    [self setViewsNeedDisplay:YES];
    if (self.colorSpace != previous)
        [self minePublishBackingChangeFromScale:self.backingScaleFactor colorSpace:previous colorChanged:YES];
}
- (NSSize)resizeIncrements { return _resizeIncrements; }
- (NSSize)aspectRatio { return _aspectRatio; }
- (void)setAspectRatio:(NSSize)ratio {
    _aspectRatio = (isfinite(ratio.width) && isfinite(ratio.height) && ratio.width > 0 && ratio.height > 0)
                       ? ratio : NSZeroSize;
}
- (NSSize)contentAspectRatio { return _contentAspectRatio; }
- (void)setContentAspectRatio:(NSSize)ratio {
    _contentAspectRatio = (isfinite(ratio.width) && isfinite(ratio.height) && ratio.width > 0 && ratio.height > 0)
                              ? ratio : NSZeroSize;
}
- (BOOL)inLiveResize { return _inLiveResize; }
- (void)setResizeIncrements:(NSSize)size {
    if (!isfinite(size.width) || !isfinite(size.height) || size.width < 0 || size.height < 0)
        mineRaise(NSInvalidArgumentException, @"Invalid window resize increments");
    _resizeIncrements = NSMakeSize(MAX(1, size.width), MAX(1, size.height));
}
@synthesize ignoresMouseEvents = _ignoresMouseEvents;
// Window ordering and its animation are owned by the Wayland compositor.
@synthesize animationBehavior = _animationBehavior;
- (void)setIgnoresMouseEvents:(BOOL)value {
    if(_ignoresMouseEvents==value)return;
    if(_visible && mine_window_set_ignores_mouse(_number,value))
        mineRaise(NSInternalInconsistencyException,@"Could not set the window input region");
    _ignoresMouseEvents=value;
}
- (void)invalidateCursorRectsForView:(NSView *)view {
    if(view.window==self)[view discardCursorRects];
}
@dynamic appearance,effectiveAppearance;
- (BOOL)isRestorable { return _explicitRestorable ? _restorable : (_style & NSWindowStyleMaskTitled)!=0; }
- (void)setRestorable:(BOOL)value { _restorable=value;_explicitRestorable=YES; }
- (void)useOptimizedDrawing:(BOOL)flag {
    // Apple documents this deprecated entry point as having no effect. Mine's
    // existing view traversal already preserves normal sibling Z ordering.
    (void)flag;
}
- (BOOL)isExcludedFromWindowsMenu { return _excludedFromWindowsMenu; }
- (void)setExcludedFromWindowsMenu:(BOOL)value {
    _excludedFromWindowsMenu=value;
    if(value)[NSApp removeWindowsItem:self];
    else if(!_closed && _title.length)[NSApp addWindowsItem:self title:_title filename:NO];
}
- (NSString *)frameAutosaveName { return _frameAutosaveName ?: @""; }
- (BOOL)setFrameAutosaveName:(NSString *)name {
    if(name && ![name isKindOfClass:NSString.class])mineRaise(NSInvalidArgumentException,@"Invalid frame autosave name");
    NSString *copy=[(name ?: @"") copy];
    @synchronized(NSWindow.class) {
        NSNumber *owner=frameNames[copy];
        if(copy.length && owner && owner.integerValue!=_number){[copy release];return NO;}
        if(_frameAutosaveName.length)[frameNames removeObjectForKey:_frameAutosaveName];
        [_frameAutosaveName release];_frameAutosaveName=copy;
        if(copy.length){if(!frameNames)frameNames=[NSMutableDictionary new];frameNames[copy]=@(_number);}
    }
    if(copy.length)[self setFrameUsingName:copy];
    return YES;
}
- (NSString *)stringWithSavedFrame {
    NSRect screen=self.screen.frame,frame=_frame;
    // The persisted descriptor excludes a normal window's toolbar, keeping
    // the top edge fixed so it can be restored with any toolbar visibility.
    if(!((_style & NSWindowStyleMaskTitled) && (_style & NSWindowStyleMaskFullSizeContentView))) {
        CGFloat toolbarHeight=[self mineToolbarReservedHeight];
        frame.origin.y+=toolbarHeight;frame.size.height=MAX(0,frame.size.height-toolbarHeight);
    }
    return [NSString stringWithFormat:@"%.17g %.17g %.17g %.17g %.17g %.17g %.17g %.17g",
        frame.origin.x,frame.origin.y,frame.size.width,frame.size.height,
        screen.origin.x,screen.origin.y,screen.size.width,screen.size.height];
}
- (void)saveFrameUsingName:(NSString *)name {
    if(!name.length)return;
    [NSUserDefaults.standardUserDefaults setObject:self.stringWithSavedFrame forKey:frameKey(name)];
    [NSUserDefaults.standardUserDefaults synchronize];
}
- (BOOL)setFrameUsingName:(NSString *)name { return [self setFrameUsingName:name force:NO]; }
- (BOOL)setFrameUsingName:(NSString *)name force:(BOOL)force {
    if(!name.length || (!force && !(_style & NSWindowStyleMaskResizable)))return NO;
    NSRect frame;
    if(!parseFrame([NSUserDefaults.standardUserDefaults objectForKey:frameKey(name)],&frame))return NO;
    [self mineApplySavedFrame:frame allowResize:YES];return YES;
}
+ (void)removeFrameUsingName:(NSString *)name {
    if(name.length){[NSUserDefaults.standardUserDefaults removeObjectForKey:frameKey(name)];[NSUserDefaults.standardUserDefaults synchronize];}
}
- (void)mineApplySavedFrame:(NSRect)frame allowResize:(BOOL)allowResize {
    if(!((_style & NSWindowStyleMaskTitled) && (_style & NSWindowStyleMaskFullSizeContentView))) {
        CGFloat toolbarHeight=[self mineToolbarReservedHeight];
        frame.origin.y-=toolbarHeight;frame.size.height+=toolbarHeight;
    }
    if (allowResize) {
        NSSize minimum=self.minSize, maximum=self.maxSize;
        frame.size.width=MAX(minimum.width,MIN(frame.size.width,maximum.width));
        frame.size.height=MAX(minimum.height,MIN(frame.size.height,maximum.height));
        if ([_delegate respondsToSelector:@selector(windowWillResize:toSize:)])
            frame.size=[_delegate windowWillResize:self toSize:frame.size];
    } else {
        frame.size=_frame.size;
    }
    [self setFrame:frame display:NO];
}
- (void)setFrameFromString:(NSString *)descriptor {
    NSRect frame;if(parseFrame(descriptor,&frame))
        [self mineApplySavedFrame:frame allowResize:(_style & NSWindowStyleMaskResizable)!=0];
}
- (void)setAlphaValue:(CGFloat)value {
    _alphaValue = value > 0 ? (value < 1 ? value : 1) : 0;
    self.viewsNeedDisplay = YES;
}
- (void)mineInvalidateQuartzWarp { self.viewsNeedDisplay=YES; }
- (CGError)mineSetQuartzWarp:(const CGSWarpPoint *)points {
    MineWindowWarp warp={0};
    if (points) {
        CGPoint local[4],screen[4];
        const unsigned corners[]={0,1,3,2};
        for (unsigned i=0;i<4;++i) {
            CGSWarpPoint p=points[corners[i]];
            if (!isfinite(p.localPoint.x) || !isfinite(p.localPoint.y) ||
                !isfinite(p.globalPoint.x) || !isfinite(p.globalPoint.y)) return kCGErrorIllegalArgument;
            local[i]=CGPointMake(p.localPoint.x,p.localPoint.y);
            screen[i]=CGPointMake(p.globalPoint.x,p.globalPoint.y);
        }
        MineProjective source,destination,sourceInverse;
        if (!mineProjectiveUnitToQuad(local[0],local[1],local[2],local[3],&source) ||
            !mineProjectiveInvert(source,&sourceInverse) ||
            !mineProjectiveUnitToQuad(screen[0],screen[1],screen[2],screen[3],&destination) ||
            !mineProjectiveInvert(destination,&warp.unitFromScreen)) return kCGErrorIllegalArgument;
        warp.sourceFromScreen=mineProjectiveMultiply(source,warp.unitFromScreen);
        CGFloat left=screen[0].x,right=left,top=screen[0].y,bottom=top;
        for (unsigned i=1;i<4;++i) {
            left=MIN(left,screen[i].x);right=MAX(right,screen[i].x);
            top=MIN(top,screen[i].y);bottom=MAX(bottom,screen[i].y);
        }
        warp.screenBounds=NSMakeRect(left,top,right-left,bottom-top);
        warp.active=YES;
    }
    @synchronized (self) { _windowWarp=warp; }
    if (NSThread.isMainThread) [self mineInvalidateQuartzWarp];
    else [self performSelectorOnMainThread:@selector(mineInvalidateQuartzWarp) withObject:nil waitUntilDone:NO];
    return kCGErrorSuccess;
}
- (void)setOpaque:(BOOL)value {
    _opaque=value;
    if(_visible && mine_window_set_opaque(_number,self.opaque))
        mineRaise(NSInternalInconsistencyException,@"Could not update window opacity policy");
    self.viewsNeedDisplay=YES;
}
- (instancetype)animator { return (id)mineAnimator(self); }
@synthesize animations = _animations;
- (NSDictionary *)animations { return _animations ?: @{}; }
- (id)animationForKey:(NSString *)key {
    id animation=self.animations[key] ?: [self.class defaultAnimationForKey:key];
    return animation==NSNull.null ? nil : animation;
}
+ (id)defaultAnimationForKey:(NSString *)key {
    return ([key isEqual:@"alphaValue"] || [key isEqual:@"frame"])
        ? [CABasicAnimation animationWithKeyPath:key] : nil;
}
- (instancetype)init {
    return [self initWithContentRect:NSMakeRect(0, 0, 500, 400)
                           styleMask:NSWindowStyleMaskTitled
                             backing:NSBackingStoreBuffered
                               defer:YES];
}
- (instancetype)initWithContentRect:(NSRect)rect
                          styleMask:(NSWindowStyleMask)style
                            backing:(NSBackingStoreType)backing
                              defer:(BOOL)defer {
    if ((self = [super init])) {
        _alphaValue = 1;
        _sharingType = NSWindowSharingReadOnly;
        _hidesOnDeactivate = [self isKindOfClass:NSPanel.class];
        _opaque = !(style & NSWindowStyleMaskHUDWindow);
        _hasShadow = (style & NSWindowStyleMaskTitled) != 0;
        if (style & NSWindowStyleMaskHUDWindow) _level = NSFloatingWindowLevel;
        _movable = YES;
        _resizeIncrements = NSMakeSize(1, 1);
        _maximumFrameSize = NSMakeSize(DBL_MAX,DBL_MAX);
        _style = style;
        _frame = [self frameRectForContentRect:rect];
        _number = __atomic_add_fetch(&numberSource, 1, __ATOMIC_RELAXED);
        _releaseOnClose = YES;
        _title = [@"" copy];
        _background = [(style & NSWindowStyleMaskHUDWindow
            ? [NSColor colorWithCalibratedWhite:32.0/255 alpha:1]
            : NSColor.windowBackgroundColor) retain];
        _content = [[NSView alloc] initWithFrame:(NSRect){NSZeroPoint, rect.size}];
        [_content setFrame:[self mineContentViewRect]];
        [_content mineSetRootWindow:self];
        _first = self;
        _dirty = YES;
        if (getenv("MINE_TRACE_WINDOW")) {
            void *f[12]; int n = backtrace(f, 12); char **s = backtrace_symbols(f, n);
            fprintf(stderr, "mine: create n=%ld rect=%g,%g %gx%g", (long)_number, rect.origin.x, rect.origin.y, rect.size.width, rect.size.height);
            for (int i = 0; i < n; i++) fprintf(stderr, " @%s", s[i]);
            fputc('\n', stderr); free(s);
        }
        [[NSApplication sharedApplication] mineRegisterWindow:self number:_number];
    }
    return self;
}
- (NSDictionary *)mineQuartzDescriptionWithDisplayHeight:(CGFloat)height {
    if (_closed || !_number) return nil;
    NSRect bounds=_frame;
    bounds.origin.y=height-NSMaxY(_frame);
    CFDictionaryRef position=CGRectCreateDictionaryRepresentation(bounds);
    if (!position) return nil;
    NSString *owner=NSProcessInfo.processInfo.processName;
    NSMutableDictionary *info=[NSMutableDictionary dictionaryWithDictionary:@{
        (NSString *)kCGWindowNumber:@(_number), (NSString *)kCGWindowLayer:@(_level),
        (NSString *)kCGWindowBounds:(id)position, (NSString *)kCGWindowAlpha:@(_alphaValue),
        (NSString *)kCGWindowStoreType:@(kCGBackingStoreBuffered),
        (NSString *)kCGWindowMemoryUsage:@(_submittedBytes), (NSString *)kCGWindowSharingState:@(_sharingType),
        (NSString *)kCGWindowOwnerPID:@(NSProcessInfo.processInfo.processIdentifier),
        (NSString *)kCGWindowIsOnscreen:@(_visible && _mineSubmittedFrame && !_miniaturized)
    }];
    CFRelease(position);
    if (owner.length) info[(NSString *)kCGWindowOwnerName]=owner;
    if (_title.length) info[(NSString *)kCGWindowName]=_title;
    return [[info copy]autorelease];
}
- (NSInteger)windowNumber {
    return _number;
}
- (NSRect)frame {
    return _frame;
}
- (NSRect)contentLayoutRect {
    NSRect rect=(NSRect){NSZeroPoint,_frame.size};
    rect.size.height=MAX(0,rect.size.height-[self mineToolbarReservedHeight]-[self mineTitlebarHeight]-[self mineTitlebarAccessoriesHeight]);
    return rect;
}
- (BOOL)titlebarAppearsTransparent { return _titlebarAppearsTransparent; }
- (void)setTitlebarAppearsTransparent:(BOOL)value {
    if(_titlebarAppearsTransparent==value)return;
    _titlebarAppearsTransparent=value;
    [self mineLayoutWindowChrome];
    [_toolbar mineLayout];
    self.viewsNeedDisplay=YES;
}
- (NSTitlebarSeparatorStyle)titlebarSeparatorStyle { return _titlebarSeparatorStyle; }
- (void)setTitlebarSeparatorStyle:(NSTitlebarSeparatorStyle)style {
    if (_titlebarSeparatorStyle == style) return;
    _titlebarSeparatorStyle = style;
    self.viewsNeedDisplay = YES;
}
- (BOOL)mineUsesContentTitlebar {
    return _titlebarAppearsTransparent&&(_style&NSWindowStyleMaskFullSizeContentView);
}
- (BOOL)mineHasTitlebarMenuButton {
    return ![self mineUsesContentTitlebar]&&NSApp.mainMenu.numberOfItems>0;
}
- (NSWindowTitleVisibility)titleVisibility { return _titleVisibility; }
- (void)setTitleVisibility:(NSWindowTitleVisibility)visibility {
    if(_titleVisibility==visibility)return;
    _titleVisibility=visibility;
    if(_toolbar) {
        _toolbarFrameContribution=MIN(_toolbarFrameContribution,[self mineToolbarReservedHeight]);
        [_content setFrame:[self mineContentViewRect]];
        [self mineUpdateToolbarFrame];
        [self mineLayoutWindowChrome];
        [_toolbar mineLayout];
        if(_visible)[self mineUpdateWindowSizeLimits];
    }
    self.viewsNeedDisplay=YES;
}
- (CGFloat)mineToolbarTitlebarOverlap {
    return _titleVisibility==NSWindowTitleHidden ? MIN([_toolbar mineHeight],[self mineTitlebarHeight]) : 0;
}
- (CGFloat)mineToolbarReservedHeight {
    return [_toolbar mineHeight]-[self mineToolbarTitlebarOverlap];
}
- (NSEdgeInsets)mineToolbarInsets {
    if(![self mineToolbarTitlebarOverlap])return NSEdgeInsetsZero;
    return NSEdgeInsetsMake(0,80,0,[self mineHasTitlebarMenuButton] ? 66 : 0);
}
- (void)mineUpdateToolbarFrame {
    _toolbarView.frame=NSMakeRect(0,NSHeight(self.contentLayoutRect)+[self mineTitlebarAccessoriesHeight],NSWidth(_frame),[_toolbar mineHeight]);
}
- (NSArray *)titlebarAccessoryViewControllers { return _titlebarAccessories ?: @[]; }
- (void)mineSetTitlebarAccessoryViewControllers:(NSArray *)controllers {
    if(controllers && ![controllers isKindOfClass:NSArray.class])
        mineRaise(NSInvalidArgumentException,@"Titlebar accessory controllers must be an array");
    // Validate the complete transaction before changing any current ownership or view hierarchy.
    NSMutableArray *seen=[NSMutableArray array];
    for(id object in controllers) {
        if(![object isKindOfClass:NSTitlebarAccessoryViewController.class] || [seen indexOfObjectIdenticalTo:object]!=NSNotFound)
            mineRaise(NSInvalidArgumentException,@"Invalid or repeated titlebar accessory controller");
        NSLayoutAttribute attr=[object layoutAttribute];
        if(attr!=NSLayoutAttributeBottom&&attr!=NSLayoutAttributeLeft&&attr!=NSLayoutAttributeRight)
            mineRaise(NSInternalInconsistencyException,@"Unsupported attached titlebar accessory layout attribute");
        if([object view]==_content)mineRaise(NSInvalidArgumentException,@"Window content cannot also be a titlebar accessory");
        [object mineAccessoryNaturalSize];[seen addObject:object];
    }
    NSArray *new=[(controllers ?: @[]) copy],*old=_titlebarAccessories;
    // The new immutable array retains the controller while its former window
    // releases the old membership and view hierarchy during automatic transfer.
    for(NSTitlebarAccessoryViewController *controller in new) {
        NSWindow *owner=[controller mineAccessoryWindow];
        if(owner&&owner!=self)[owner mineRemoveTitlebarAccessory:controller];
    }
    for(NSTitlebarAccessoryViewController *controller in old)if([seen indexOfObjectIdenticalTo:controller]==NSNotFound) {
        NSView *view=controller.view;
        if([self.firstResponder isKindOfClass:NSView.class] && [(NSView *)self.firstResponder isDescendantOf:view])
            [self makeFirstResponder:nil];
        [[controller mineAccessoryContainer] removeFromSuperview];[controller mineSetAccessoryWindow:nil];
    }
    _titlebarAccessories=new;
    for(NSTitlebarAccessoryViewController *controller in new)[controller mineSetAccessoryWindow:self];
    [old release];[self mineTitlebarAccessoriesChanged];
}
- (void)addTitlebarAccessoryViewController:(NSTitlebarAccessoryViewController *)controller {
    [self insertTitlebarAccessoryViewController:controller atIndex:self.titlebarAccessoryViewControllers.count];
}
- (void)insertTitlebarAccessoryViewController:(NSTitlebarAccessoryViewController *)controller atIndex:(NSInteger)index {
    NSArray *current=self.titlebarAccessoryViewControllers;
    if(index<0 || (NSUInteger)index>current.count)mineRaise(NSInternalInconsistencyException,@"Titlebar accessory insertion index outside array");
    if(![controller isKindOfClass:NSTitlebarAccessoryViewController.class])mineRaise(NSInternalInconsistencyException,@"Only NSTitlebarAccessoryViewController supported");
    if([current indexOfObjectIdenticalTo:controller]!=NSNotFound)return;
    NSMutableArray *items=[current mutableCopy];
    @try {[items insertObject:controller atIndex:(NSUInteger)index];[self mineSetTitlebarAccessoryViewControllers:items];}
    @finally {[items release];}
}
- (void)removeTitlebarAccessoryViewControllerAtIndex:(NSInteger)index {
    NSArray *current=self.titlebarAccessoryViewControllers;
    if(index<0 || (NSUInteger)index>=current.count)mineRaise(NSRangeException,@"Titlebar accessory removal index outside array");
    NSMutableArray *items=[current mutableCopy];
    @try {[items removeObjectAtIndex:(NSUInteger)index];[self mineSetTitlebarAccessoryViewControllers:items];}
    @finally {[items release];}
}
- (void)mineRemoveTitlebarAccessory:(NSTitlebarAccessoryViewController *)controller {
    NSArray *items=self.titlebarAccessoryViewControllers;
    for(NSUInteger i=0;i<items.count;++i)if(items[i]==controller){[self removeTitlebarAccessoryViewControllerAtIndex:i];return;}
}
- (CGFloat)mineTitlebarAccessoriesHeight {
    if(!(_style & NSWindowStyleMaskTitled) || (_style & NSWindowStyleMaskDocModalWindow))return 0;
    CGFloat height=0;
    for(NSTitlebarAccessoryViewController *controller in _titlebarAccessories) {
        if(controller.layoutAttribute!=NSLayoutAttributeBottom || controller.hidden)continue;
        CGFloat amount=[controller mineAccessoryNaturalSize].height;
        if(_style & NSWindowStyleMaskFullScreen)amount=MIN(amount,controller.fullScreenMinHeight);
        if(!isfinite(height+amount))mineRaise(NSInvalidArgumentException,@"Titlebar accessory height overflow");
        height+=amount;
    }
    return height;
}
- (void)mineTitlebarAccessoriesChanged {
    if(_layingOutTitlebarAccessories)return;
    [self mineLayoutWindowChrome];
    [_content setFrame:[self mineContentViewRect]];
    [self mineUpdateToolbarFrame];
    if(_visible)[self mineUpdateWindowSizeLimits];self.viewsNeedDisplay=YES;
}
- (void)mineLayoutTitlebarAccessories {
    if(_layingOutTitlebarAccessories)return;
    _layingOutTitlebarAccessories=YES;
    @try {
        if(_titlebarAccessories.count && !_titlebarAccessoryRoot) {
            _titlebarAccessoryRoot=[[MineTitlebarAccessoryRoot alloc] initWithFrame:NSZeroRect];
            _titlebarAccessoryRoot.autoresizesSubviews=NO;[_titlebarAccessoryRoot mineSetRootWindow:self];
            _titlebarAccessorySideRoot=[[MineTitlebarAccessoryRoot alloc]initWithFrame:NSZeroRect];
            _titlebarAccessorySideRoot.autoresizesSubviews=NO;[_titlebarAccessoryRoot addSubview:_titlebarAccessorySideRoot];
        }
        _titlebarAccessoryRoot.frame=(NSRect){NSZeroPoint,_frame.size};
        CGFloat title=[self mineTitlebarHeight],width=NSWidth(_frame),bottom=NSHeight(_frame)-title-[self mineToolbarReservedHeight];
        _titlebarAccessorySideRoot.frame=NSMakeRect(0,NSHeight(_frame)-title,width,title);
        // Only reserve Mine's existing traffic-control slot when this style
        // actually requests window controls. Titled-only Native calibration has
        // no controls and places left/right accessories at the two exact edges.
        BOOL controls=(_style&(NSWindowStyleMaskClosable|NSWindowStyleMaskMiniaturizable|NSWindowStyleMaskResizable))!=0;
        CGFloat left=controls?80:0;
        CGFloat menuReserve=[self mineHasTitlebarMenuButton] ? [MineWindowMenusButton preferredWidth]+6 : 0;
        CGFloat right=MAX(left,width-menuReserve);
        BOOL allowed=(_style & NSWindowStyleMaskTitled) && !(_style & NSWindowStyleMaskDocModalWindow);
        for(NSTitlebarAccessoryViewController *controller in _titlebarAccessories) {
            NSView *container=[controller mineAccessoryContainer];
            NSView *host=controller.layoutAttribute==NSLayoutAttributeBottom?_titlebarAccessoryRoot:_titlebarAccessorySideRoot;
            if(container.superview!=host)[host addSubview:container];
            NSSize natural=[controller mineAccessoryNaturalSize],content=natural;NSRect frame=NSZeroRect;
            if(controller.layoutAttribute==NSLayoutAttributeBottom) {
                CGFloat height=allowed && !controller.hidden ? natural.height:0;
                if(_style & NSWindowStyleMaskFullScreen)height=MIN(height,controller.fullScreenMinHeight);
                bottom-=height;frame=NSMakeRect(0,MAX(0,bottom),width,MIN(height,MAX(0,bottom+height)));
                content.width=width;
            } else {
                CGFloat available=MAX(0,right-left),take=MIN(natural.width,available);
                if(controller.layoutAttribute==NSLayoutAttributeLeft){frame=NSMakeRect(left,0,take,title);left+=take;}
                else{right-=take;frame=NSMakeRect(right,0,take,title);}
                if(!allowed)frame.size.height=0;
                content.width=take;content.height=frame.size.height;
            }
            [controller mineSetAccessoryFrame:frame contentSize:content];
        }
    } @finally { _layingOutTitlebarAccessories=NO; }
}
- (NSRect)mineTitlebarTextFrameWithHeight:(CGFloat)height {
    CGFloat width=NSWidth(_frame);
    BOOL controls=(_style&(NSWindowStyleMaskClosable|NSWindowStyleMaskMiniaturizable|NSWindowStyleMaskResizable))!=0;
    CGFloat left=controls ? 80 : 6;
    CGFloat right=width-([self mineHasTitlebarMenuButton] ? [MineWindowMenusButton preferredWidth]+10 : 6);
    for(NSTitlebarAccessoryViewController *controller in _titlebarAccessories) {
        if(controller.hidden)continue;
        NSRect frame=[controller mineAccessoryContainer].frame;
        if(controller.layoutAttribute==NSLayoutAttributeLeft)left=MAX(left,NSMaxX(frame));
        else if(controller.layoutAttribute==NSLayoutAttributeRight)right=MIN(right,NSMinX(frame));
    }
    // Keep the title centered in the window, shrinking symmetrically to avoid either accessory edge.
    CGFloat half=MAX(0,MIN(width/2-left,right-width/2));
    return NSMakeRect(width/2-half,([self mineTitlebarHeight]-height)/2,half*2,height);
}
static CGFloat titlebarHeightForStyle(Class windowClass, NSWindowStyleMask style) {
    if (!(style & NSWindowStyleMaskTitled) || (style & (NSWindowStyleMaskFullScreen | NSWindowStyleMaskDocModalWindow))) return 0;
    return (style & NSWindowStyleMaskUtilityWindow) && [windowClass isSubclassOfClass:NSPanel.class] ? 19 : 28;
}
- (CGFloat)mineTitlebarHeight {
    return titlebarHeightForStyle(self.class, _style);
}
- (NSRect)mineContentViewRect {
    return (_style & NSWindowStyleMaskTitled) && (_style & NSWindowStyleMaskFullSizeContentView)
        ? (NSRect){NSZeroPoint,_frame.size} : self.contentLayoutRect;
}
- (void)mineLayoutWindowChrome {
    CGFloat height=[self mineTitlebarHeight];
    if(height && !_titlebarView) {
        _titlebarView=[[MineWindowTitlebar alloc] initWithFrame:NSZeroRect];
        [_titlebarView mineSetRootWindow:self];
        for(NSUInteger i=0;i<3;i++) {
            MineWindowButton *button=[[[MineWindowButton alloc] initWithFrame:NSZeroRect] autorelease];
            button.tag=i;button.title=@"";button.target=self;button.action=@selector(mineWindowButton:);
            [_titlebarView addSubview:button];
        }
        MineWindowMenusButton *menu=[[[MineWindowMenusButton alloc] initWithFrame:NSZeroRect] autorelease];menu.tag=1000;menu.title=@"Menus";[_titlebarView addSubview:menu];
    }
    _titlebarView.hidden=height==0;
    _titlebarView.frame=NSMakeRect(0,MAX(0,NSHeight(_frame)-height),NSWidth(_frame),height);
    NSWindowStyleMask flags[]={NSWindowStyleMaskClosable,NSWindowStyleMaskMiniaturizable,NSWindowStyleMaskResizable};
    for(NSButton *button in _titlebarView.subviews) {
        if(button.tag==1000){
            CGFloat width=NSWidth(_frame),left=(_style&(flags[0]|flags[1]|flags[2])) ? 80 : 0;
            CGFloat buttonWidth=MIN([MineWindowMenusButton preferredWidth],MAX(0,width-left-6));
            button.frame=NSMakeRect(width-buttonWidth-6,MAX(0,(height-20)/2),buttonWidth,MIN(20,height));
            button.hidden=![self mineHasTitlebarMenuButton]||buttonWidth<22;
            button.enabled=[NSApp mineAllowsInput:self];
            continue;
        }
        button.frame=NSMakeRect(11+22*button.tag,(height-16)/2,16,16);
        BOOL enabled=(_style & flags[button.tag])!=0;
        if(button.enabled!=enabled)button.enabled=enabled;
    }
    [self mineLayoutTitlebarAccessories];
}
- (NSButton *)standardWindowButton:(NSWindowButton)type {
    [self mineLayoutWindowChrome];
    if(type==NSWindowFullScreenButton)type=NSWindowZoomButton;
    return type<3 && [self mineTitlebarHeight] ? (NSButton *)_titlebarView.subviews[type] : nil;
}
- (void)mineWindowButton:(NSButton *)button {
    if(button.tag==NSWindowCloseButton)[self performClose:button];
    else if(button.tag==NSWindowMiniaturizeButton)[self performMiniaturize:button];
    else if(_collectionBehavior & NSWindowCollectionBehaviorFullScreenNone)[self performZoom:button];
    else [self toggleFullScreen:button];
}
+ (NSRect)frameRectForContentRect:(NSRect)rect styleMask:(NSWindowStyleMask)style {
    if (!(style & NSWindowStyleMaskFullSizeContentView))
        rect.size.height += titlebarHeightForStyle(self, style);
    return rect;
}
+ (NSRect)contentRectForFrameRect:(NSRect)rect styleMask:(NSWindowStyleMask)style {
    if (!(style & NSWindowStyleMaskFullSizeContentView))
        rect.size.height = MAX(0, rect.size.height - titlebarHeightForStyle(self, style));
    return rect;
}
- (NSRect)frameRectForContentRect:(NSRect)rect {
    // AppKit owns its decorations; Wayland receives one complete client frame.
    if(!((_style & NSWindowStyleMaskTitled) && (_style & NSWindowStyleMaskFullSizeContentView)))
        rect.size.height += [self mineToolbarReservedHeight]+[self mineTitlebarHeight]+[self mineTitlebarAccessoriesHeight];
    return rect;
}
- (void)recalculateKeyViewLoop {
    [_content _setDefaultKeyViewLoop];
    _keyViewLoopDirty=NO;
}
- (BOOL)mineCanContinueFieldEditing { return !_closed; }
- (void)mineSelectKeyViewRelativeTo:(NSView *)view forward:(BOOL)forward {
    NSSelectionDirection prior = _keyViewSelectionDirection;
    _keyViewSelectionDirection = forward ? NSSelectingNext : NSSelectingPrevious;
    @try {
        if (_keyViewLoopDirty) [self recalculateKeyViewLoop];
        if (view && view.window != self) return;
        NSView *candidate = forward ? view.nextValidKeyView : view.previousValidKeyView;
        if (!candidate && _initial.window == self && _initial.canBecomeKeyView) candidate = _initial;
        if (!candidate) candidate = forward ? _content.nextValidKeyView : _content.previousValidKeyView;
        if (candidate.window != self) return;
        if ([candidate isKindOfClass:NSTextField.class]) [(NSTextField *)candidate selectText:nil];
        else if (candidate) [self makeFirstResponder:candidate];
    } @finally {
        _keyViewSelectionDirection = prior;
    }
}
- (NSSelectionDirection)keyViewSelectionDirection { return _keyViewSelectionDirection; }
- (void)selectNextKeyView:(id)sender {
    NSResponder *responder=self.firstResponder;
    [self mineSelectKeyViewRelativeTo:[responder isKindOfClass:NSView.class]?(NSView *)responder:nil forward:YES];
}
- (void)selectPreviousKeyView:(id)sender {
    NSResponder *responder=self.firstResponder;
    [self mineSelectKeyViewRelativeTo:[responder isKindOfClass:NSView.class]?(NSView *)responder:nil forward:NO];
}
- (void)selectNextTab:(id)sender { (void)sender; }
- (void)selectPreviousTab:(id)sender { (void)sender; }
- (BOOL)isMiniaturizable { return (_style & NSWindowStyleMaskMiniaturizable) != 0; }
- (BOOL)isResizable { return (_style & NSWindowStyleMaskResizable) != 0; }
- (NSSize)contentResizeIncrements { return _resizeIncrements; }
- (void)setContentResizeIncrements:(NSSize)size {
    _resizeIncrements = NSMakeSize(MAX(1, size.width), MAX(1, size.height));
}
// AppKit's window-level drag registration is a conveniences that forwards to
// the content view, which owns the actual pasteboard registration.
- (void)registerForDraggedTypes:(NSArray<NSString *> *)types {
    [self.contentView registerForDraggedTypes:types];
}
- (void)unregisterDraggedTypes {
    [self.contentView unregisterDraggedTypes];
}
- (void)selectKeyViewFollowingView:(NSView *)view {
    [self mineSelectKeyViewRelativeTo:view forward:YES];
}
- (void)selectKeyViewPrecedingView:(NSView *)view {
    [self mineSelectKeyViewRelativeTo:view forward:NO];
}
- (BOOL)autorecalculatesKeyViewLoop { return _autorecalculatesKeyViewLoop; }
- (void)setAutorecalculatesKeyViewLoop:(BOOL)enabled {
    _autorecalculatesKeyViewLoop=enabled;
    _keyViewLoopDirty=enabled;
}
- (void)mineInvalidateKeyViewLoop {
    _keyViewLoopDirty=_autorecalculatesKeyViewLoop;
}
- (NSRect)contentRectForFrameRect:(NSRect)rect {
    if(!((_style & NSWindowStyleMaskTitled) && (_style & NSWindowStyleMaskFullSizeContentView)))
        rect.size.height = MAX(0,rect.size.height-[self mineToolbarReservedHeight]-[self mineTitlebarHeight]-[self mineTitlebarAccessoriesHeight]);
    return rect;
}
- (NSSize)minSize {
    if(!_hasContentMinimum) {
        if(_hasFrameMinimum)return _minimumFrameSize;
        return NSMakeSize(0,(_style & NSWindowStyleMaskTitled) && (_style & NSWindowStyleMaskFullSizeContentView) ? 0 : [self mineTitlebarHeight]);
    }
    return [self frameRectForContentRect:(NSRect){NSZeroPoint,_minimumContentSize}].size;
}
- (NSSize)contentMinSize {
    if(_hasContentMinimum)return _minimumContentSize;
    if(!_hasFrameMinimum)return NSZeroSize;
    return [self contentRectForFrameRect:(NSRect){NSZeroPoint,_minimumFrameSize}].size;
}
- (NSSize)maxSize {
    if(!_hasContentMaximum)return _maximumFrameSize;
    return [self frameRectForContentRect:(NSRect){NSZeroPoint,_maximumContentSize}].size;
}
- (NSSize)contentMaxSize {
    if(_hasContentMaximum)return _maximumContentSize;
    return [self contentRectForFrameRect:(NSRect){NSZeroPoint,_maximumFrameSize}].size;
}
- (void)mineUpdateWindowSizeLimits {
    NSSize size=self.minSize;
    if(size.height>INT_MAX)mineRaise(NSInvalidArgumentException,@"Minimum window height exceeds xdg-shell range");
    NSSize maximum=self.maxSize;
    // Large finite AppKit maxima (including VLC's FLT_MAX) mean no attainable
    // protocol bound. Wayland uses zero for an unconstrained dimension.
    maximum.width=maximum.width>INT_MAX ? 0 : MAX(ceil(maximum.width),ceil(size.width));
    maximum.height=maximum.height>INT_MAX ? 0 : MAX(ceil(maximum.height),ceil(size.height));
    if(!(_style & NSWindowStyleMaskResizable))size=maximum=windowSurfaceSize(_frame.size);
    if(_visible && mine_window_set_size_limits(_number,(int32_t)ceil(size.width),(int32_t)ceil(size.height),(int32_t)maximum.width,(int32_t)maximum.height))
        mineRaise(NSInternalInconsistencyException,@"Could not set xdg-shell window size limits");
}
static void validateMinimum(NSSize size) {
    if(!isfinite(size.width) || !isfinite(size.height) || size.width<0 || size.height<0 ||
       size.width>INT_MAX || size.height>INT_MAX)
        mineRaise(NSInvalidArgumentException,@"Invalid minimum window size");
}
- (void)setMinSize:(NSSize)size {
    validateMinimum(size);_minimumFrameSize=size;_hasFrameMinimum=YES;[self mineUpdateWindowSizeLimits];
}
- (void)setContentMinSize:(NSSize)size {
    validateMinimum(size);_minimumContentSize=size;_hasContentMinimum=YES;[self mineUpdateWindowSizeLimits];
}
static void validateMaximum(NSSize size) {
    if(!isfinite(size.width) || !isfinite(size.height) || size.width<0 || size.height<0)
        mineRaise(NSInvalidArgumentException,@"Invalid maximum window size");
}
- (void)setMaxSize:(NSSize)size {
    validateMaximum(size);_maximumFrameSize=size;[self mineUpdateWindowSizeLimits];
}
- (void)setContentMaxSize:(NSSize)size {
    validateMaximum(size);_maximumContentSize=size;_hasContentMaximum=YES;[self mineUpdateWindowSizeLimits];
}
- (NSToolbar *)toolbar { return _toolbar; }
- (void)setToolbar:(NSToolbar *)toolbar {
    if (_toolbar==toolbar) return;
    [toolbar retain];
    NSWindow *owner=[toolbar mineWindow];
    if (owner && owner!=self) owner.toolbar=nil;
    if ([self.firstResponder isKindOfClass:NSView.class] && _toolbarView &&
        [(NSView *)self.firstResponder isDescendantOf:_toolbarView])
        [self makeFirstResponder:nil];
    [_toolbarView mineSetRootWindow:nil];
    _toolbarView=nil;
    [_toolbar mineSetWindow:nil]; [_toolbar release];
    _toolbar=toolbar;
    _toolbarView=[_toolbar mineView];
    _updatingToolbar=YES;
    @try {
        [_toolbar mineSetWindow:self];
        [_toolbarView mineSetRootWindow:self];
    } @finally { _updatingToolbar=NO; }
    [self mineToolbarChangedForAttachment:YES];
}
- (void)toggleToolbarShown:(id)sender { _toolbar.visible=!_toolbar.visible; }
- (void)mineToolbarChanged { [self mineToolbarChangedForAttachment:NO]; }
- (void)mineToolbarChangedForAttachment:(BOOL)attaching {
    [self mineUpdateWindowSizeLimits];
    if (_updatingToolbar) return;
    CGFloat height=[_toolbar mineHeight],contribution=0;
    NSRect frame=_frame,visible=self.screen.visibleFrame;
    if(!((_style & NSWindowStyleMaskTitled) && (_style & NSWindowStyleMaskFullSizeContentView))) {
        CGFloat baseHeight=MAX(0,_frame.size.height-_toolbarFrameContribution);
        contribution=[self mineToolbarReservedHeight];
        // Toolbars occupy the existing frame when adding them would make the
        // window taller than its work area. Remember only the height actually
        // added to the frame, so hiding/detaching reverses that contribution.
        if(contribution>0 && NSHeight(visible)>0 && baseHeight+contribution>NSHeight(visible))
            contribution=attaching ? 0 : _toolbarFrameContribution;
        frame.size.height=baseHeight+contribution;
        frame.origin.y+=_frame.size.height-frame.size.height;
        if(frame.size.height!=_frame.size.height && frame.size.height<=NSHeight(visible))
            frame.origin.y=MAX(frame.origin.y,NSMinY(visible));
    }
    if(!NSEqualRects(_frame,frame)) [self setFrame:frame display:NO];
    _toolbarFrameContribution=contribution;
    [_content setFrame:[self mineContentViewRect]];
    [self mineUpdateToolbarFrame];
    _layoutToolbarHeight=height;
    [self mineLayoutWindowChrome];
    [_toolbar mineLayout]; self.viewsNeedDisplay=YES;
}
- (NSWindowStyleMask)styleMask {
    return _style;
}
- (void)setStyleMask:(NSWindowStyleMask)style {
    if(_style==style)return;
    NSSize size=[self contentRectForFrameRect:_frame].size;
    if((style & NSWindowStyleMaskDocModalWindow) && !(_style & NSWindowStyleMaskDocModalWindow)) {
        [_titlebarView mineSetRootWindow:nil];[_titlebarView release];_titlebarView=nil;
    }
    _style = style;
    NSRect frame=_frame;frame.size=[self frameRectForContentRect:(NSRect){NSZeroPoint,size}].size;
    [self setFrame:frame display:NO];
    [self mineLayoutWindowChrome];
    [_content setFrame:[self mineContentViewRect]];self.viewsNeedDisplay=YES;
    if(_visible)[self mineUpdateWindowSizeLimits];
}
- (void)setLevel:(NSWindowLevel)level {
    _level=level;
    [NSApp mineOrder:self front:YES];
}
- (void)toggleFullScreen:(id)sender {
    if(_collectionBehavior & NSWindowCollectionBehaviorFullScreenNone)return;
    if(!_visible)[self orderFront:sender];
    BOOL fullscreen=!(_hasFullscreenRequest ? _requestedFullscreen : mine_window_fullscreen_state(_number));
    if(mine_window_set_fullscreen(_number,fullscreen))
        mineRaise(NSInternalInconsistencyException,@"Could not request xdg-shell fullscreen state");
    _hasFullscreenRequest=YES;_requestedFullscreen=fullscreen;
    [NSNotificationCenter.defaultCenter postNotificationName:fullscreen ? NSWindowWillEnterFullScreenNotification : NSWindowWillExitFullScreenNotification object:self];
}
- (BOOL)isMiniaturized { return _miniaturized; }
- (void)performMiniaturize:(id)sender { if(_style & NSWindowStyleMaskMiniaturizable)[self miniaturize:sender]; }
- (void)miniaturize:(id)sender {
    if(!_visible || _miniaturized || _miniaturizing || _closed)return;
    _miniaturizing=YES;
    @try {
        [NSNotificationCenter.defaultCenter postNotificationName:NSWindowWillMiniaturizeNotification object:self];
        if(_closed)return;
        if(mine_window_minimize(_number))mineRaise(NSInternalInconsistencyException,@"Could not request window minimization");
        _miniaturized=YES;
        [self mineScheduleOcclusionChange];
        [NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidMiniaturizeNotification object:self];
    } @finally { _miniaturizing=NO; }
}
- (void)deminiaturize:(id)sender {
    if(!_miniaturized)return;
    _miniaturized=NO;[self makeKeyAndOrderFront:sender];
    [self mineScheduleOcclusionChange];
    mine_window_activate(_number);
    [NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidDeminiaturizeNotification object:self];
}
- (BOOL)isZoomed { return _visible && mine_window_maximized_state(_number); }
- (void)performZoom:(id)sender { if(_style & NSWindowStyleMaskResizable)[self zoom:sender]; }
- (void)zoom:(id)sender {
    if (getenv("MINE_TRACE_WINDOW")) {
        void *f[12]; int n = backtrace(f, 12); char **s = backtrace_symbols(f, n);
        fprintf(stderr, "mine: zoom n=%ld", (long)_number);
        for (int i = 1; i < n; i++) fprintf(stderr, " @%s", s[i]);
        fputc('\n', stderr); free(s);
    }
    if(!_visible)[self orderFront:sender];
    if(mine_window_set_maximized(_number,!self.zoomed))mineRaise(NSInternalInconsistencyException,@"Could not request window zoom");
}
- (NSString *)title {
    return _title;
}
- (BOOL)isDocumentEdited { return _documentEdited; }
- (void)setDocumentEdited:(BOOL)edited {
    if (_documentEdited == edited) return;
    _documentEdited = edited;
    // The close button is the first of the standard buttons in this titlebar.
    [_titlebarView.subviews.firstObject setNeedsDisplay:YES];
}
- (NSURL *)representedURL { return _representedURL; }
- (void)setRepresentedURL:(NSURL *)url {
    if (url && ![url isKindOfClass:NSURL.class]) mineRaise(NSInvalidArgumentException,@"Invalid represented URL");
    NSURL *copy=[url copy];[_representedURL release];_representedURL=copy;
}
- (NSString *)representedFilename { return _representedURL.isFileURL ? _representedURL.path : @""; }
- (void)setRepresentedFilename:(NSString *)filename {
    self.representedURL=filename.length ? [NSURL fileURLWithPath:filename] : nil;
}
- (void)setTitleWithRepresentedFilename:(NSString *)filename {
    self.representedFilename=filename;self.title=filename.lastPathComponent ?: @"";
}
- (void)setTitle:(NSString *)title {
    NSString *copy = [title copy];
    [_title release];
    _title = copy;
    self.viewsNeedDisplay=YES;
    if(!_closed)[NSApp changeWindowsItem:self title:_title filename:NO];
    if (_visible)
        mine_window_title(_number, _title.UTF8String);
}
- (id<NSWindowDelegate>)delegate {
    return _delegate;
}
- (void)setDelegate:(id<NSWindowDelegate>)delegate {
    NSNotificationCenter *c = NSNotificationCenter.defaultCenter;
    id old = _delegate;
    _delegate = delegate;
    NSString *names[] = {NSWindowWillCloseNotification, NSWindowDidResizeNotification,
                         NSWindowDidMoveNotification, NSWindowDidBecomeKeyNotification,
                         NSWindowDidResignKeyNotification,NSWindowWillEnterFullScreenNotification,NSWindowDidEnterFullScreenNotification,
                         NSWindowWillExitFullScreenNotification,NSWindowDidExitFullScreenNotification,
                         NSWindowWillMiniaturizeNotification,NSWindowDidMiniaturizeNotification,NSWindowDidDeminiaturizeNotification,
                         NSWindowDidBecomeMainNotification,NSWindowDidResignMainNotification,NSWindowWillMoveNotification,
                         NSWindowWillBeginSheetNotification,NSWindowDidEndSheetNotification,NSWindowDidChangeBackingPropertiesNotification,
                         NSWindowDidChangeOcclusionStateNotification};
    SEL methods[] = {@selector(windowWillClose:), @selector(windowDidResize:),
                     @selector(windowDidMove:), @selector(windowDidBecomeKey:),
                     @selector(windowDidResignKey:),@selector(windowWillEnterFullScreen:),@selector(windowDidEnterFullScreen:),
                     @selector(windowWillExitFullScreen:),@selector(windowDidExitFullScreen:),
                     @selector(windowWillMiniaturize:),@selector(windowDidMiniaturize:),@selector(windowDidDeminiaturize:),
                     @selector(windowDidBecomeMain:),@selector(windowDidResignMain:),@selector(windowWillMove:),
                     @selector(windowWillBeginSheet:),@selector(windowDidEndSheet:),@selector(windowDidChangeBackingProperties:),
                     @selector(windowDidChangeOcclusionState:)};
    for (unsigned i = 0; i < sizeof(names)/sizeof(names[0]); i++) {
        if (old)
            [c removeObserver:old name:names[i] object:self];
        if ([delegate respondsToSelector:methods[i]])
            [c addObserver:delegate selector:methods[i] name:names[i] object:self];
    }
}
- (NSView *)contentView {
    return _content;
}
- (void)setContentView:(NSView *)view {
    if (_content == view)
        return;
    NSViewController *oldController = nil;
    if (_contentController && _contentController.view != view) {
        oldController = _contentController;
        _contentController = nil;
    }
    [view retain];
    NSWindow *owner = view.window;
    if (owner && owner.contentView == view)
        [owner setContentView:nil];
    else
        [view removeFromSuperview];
    if ([self.firstResponder isKindOfClass:[NSView class]] &&
        [(NSView *)self.firstResponder isDescendantOf:_content])
        [self makeFirstResponder:nil];
    NSView *old = _content;
    [old mineSetRootWindow:nil];
    _content = view;
    [_content setFrame:[self mineContentViewRect]];
    [_content mineSetRootWindow:self];
    [old release];
    [oldController release];
    [self setViewsNeedDisplay:YES];
}
- (NSWindowController *)windowController {
    return _controller;
}
- (void)setWindowController:(NSWindowController *)c {
    _controller = c;
}
- (NSViewController *)contentViewController {
    return _contentController;
}
- (void)setContentViewController:(NSViewController *)c {
    if (c == _contentController)
        return;
    NSView *v = c.view;
    NSViewController *old = _contentController;
    _contentController = [c retain];
    self.contentView = v;
    [old release];
}
- (NSColor *)backgroundColor {
    return _background;
}
- (void)setBackgroundColor:(NSColor *)color {
    NSColor *old = _background;
    _background = [color retain];
    [old release];
    [self setViewsNeedDisplay:YES];
}
- (void)setFrame:(NSRect)frame display:(BOOL)display {
    if (!isfinite(frame.size.width) || !isfinite(frame.size.height) ||
        !isfinite(frame.origin.x) || !isfinite(frame.origin.y))
        mineRaise(NSInvalidArgumentException, @"Invalid window frame");
    frame = CGRectStandardize(frame);
    if (_visible&&!emptyWindowSize(frame.size))
        pixelSize(frame.size);
    BOOL resized = !NSEqualSizes(_frame.size, frame.size),
         moved = !NSEqualPoints(_frame.origin, frame.origin);
    NSPoint movement=NSMakePoint(frame.origin.x-_frame.origin.x,frame.origin.y-_frame.origin.y);
    if (resized && getenv("MINE_TRACE_WINDOW")) {
        void *f[12]; int n = backtrace(f, 12); char **s = backtrace_symbols(f, n);
        fprintf(stderr, "mine: resize n=%ld %.17gx%.17g", (long)_number, frame.size.width, frame.size.height);
        for (int i = 1; i < n; i++) fprintf(stderr, " @%s", s[i]);
        fputc('\n', stderr); free(s);
    }
    _frame = frame;
    if(moved) {
        _movingChildWindows=YES;
        @try {for(NSWindow *child in self.childWindows)
            [child setFrameOrigin:NSMakePoint(child.frame.origin.x+movement.x,child.frame.origin.y+movement.y)];}
        @finally {_movingChildWindows=NO;}
    }
    if (resized) {
        _toolbarFrameContribution=(_style & NSWindowStyleMaskTitled) &&
            (_style & NSWindowStyleMaskFullSizeContentView) ? 0 : [self mineToolbarReservedHeight];
        if(_visible && !(_style & NSWindowStyleMaskResizable))[self mineUpdateWindowSizeLimits];
        [_content setFrame:[self mineContentViewRect]];
        [self mineUpdateToolbarFrame];
        _layoutToolbarHeight=[_toolbar mineHeight];
        [self mineLayoutWindowChrome];
        [_toolbar mineLayout];
        if(self.sheetParent)[self minePlaceSheetAbove:[self mineSheetPresentationParent]];
        [self minePositionAttachedSheets];
        [self setViewsNeedDisplay:YES];
        [NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidResizeNotification
                                                          object:self];
    }
    if (moved) {
        [self mineRefreshBackingScale];
        [_content minePostGlobalFrameChange];
        [NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidMoveNotification
                                                          object:self];
    }
    if(resized&&emptyWindowSize(_frame.size))[self mineSuspendEmptyWindowContent];
    if(resized||moved) {
        if(_childParent)[self mineUpdateChildHostPlacementRelativeTo:nil];
        [self mineOrderChildSurfaces];
    }
    if((resized || moved) && _frameAutosaveName.length)[self saveFrameUsingName:_frameAutosaveName];
    if (display)
        [self displayIfNeeded];
}
- (void)setFrame:(NSRect)frame display:(BOOL)display animate:(BOOL)animate {
    [self setFrame:frame display:display];
}
- (void)setContentSize:(NSSize)s {
    if(!isfinite(s.width) || !isfinite(s.height) || s.width<0 || s.height<0)
        mineRaise(NSInvalidArgumentException,@"Invalid window content size");
    s=[self frameRectForContentRect:(NSRect){NSZeroPoint,s}].size;
    NSSize minimum=self.minSize,maximum=self.maxSize;
    // A conflicting minimum wins, matching the compositor's effective limits.
    s.width=MAX(minimum.width,MIN(s.width,maximum.width));
    s.height=MAX(minimum.height,MIN(s.height,maximum.height));
    NSPoint origin=_frame.origin;origin.y+=_frame.size.height-s.height;
    [self setFrame:(NSRect){origin,s} display:YES];
}
- (void)setFrameOrigin:(NSPoint)p {
    [self setFrame:(NSRect){p, _frame.size} display:NO];
}
- (void)center {
    NSScreen *screen=self.screen ?: NSScreen.mainScreen;
    if (!screen) return;
    NSRect visible=screen.visibleFrame;
    // Use logical points on the current display. Optical centering leaves
    // twice as much free space below as above, keeping oversized titlebars visible.
    CGFloat freeHeight=MAX(0,NSHeight(visible)-NSHeight(_frame));
    [self setFrameOrigin:NSMakePoint(NSMidX(visible)-NSWidth(_frame)/2,
        NSMaxY(visible)-NSHeight(_frame)-freeHeight/3)];
}
- (BOOL)isVisible {
    return _visible;
}
/* Public but rarely used setter; SDL drives window visibility through it. */
- (void)setIsVisible:(BOOL)visible {
    if (visible) {
        if (!_visible) [self orderFront:nil];
    } else if (_visible) {
        [self orderOut:nil];
    }
}
- (BOOL)isOnActiveSpace {
    int state=mine_window_on_active_space(_number);
    // xdg-shell has no workspace identity. On compositors without a desktop
    // provider, expose the single logical space available to this client.
    return state<0 ? YES : state!=0;
}
- (void)encodeWithCoder:(NSCoder *)coder {
    // NSWindow's legacy nib template decoder is separate from ordinary object
    // archiving. Inheriting NSResponder's encoder would discard window state.
    [NSException raise:NSInvalidArchiveOperationException format:@"NSWindow does not support keyed archiving"];
}
- (NSWindowOcclusionState)occlusionState {
    // xdg-shell supplies no complete coverage information. Keep mapped windows
    // drawable unless our actual hide, minimize, or alpha state makes them hidden.
    return _visible && _mineSubmittedFrame && !_miniaturized && _alphaValue > 0 && !NSApp.hidden
        ? NSWindowOcclusionStateVisible : 0;
}
- (void)mineScheduleOcclusionChange {
    if (_mineOcclusionNotificationScheduled || self.occlusionState == _mineReportedOcclusionState)
        return;
    _mineOcclusionNotificationScheduled = YES;
    // Publish after the submitted first frame and the caller's show operation.
    // Layer delegates can then invalidate an exposure consumed during creation.
    [NSRunLoop.mainRunLoop performInModes:@[NSRunLoopCommonModes] block:^{
        _mineOcclusionNotificationScheduled = NO;
        NSWindowOcclusionState state = self.occlusionState;
        if (state == _mineReportedOcclusionState)
            return;
        _mineReportedOcclusionState = state;
        if (getenv("MINE_TRACE_GPU_UI"))
            fprintf(stderr,"mine: window occlusion window=%ld state=%lu\n",(long)_number,(unsigned long)state);
        [NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidChangeOcclusionStateNotification object:self];
    }];
}
- (BOOL)isReleasedWhenClosed {
    return _releaseOnClose;
}
- (void)setReleasedWhenClosed:(BOOL)value {
    _releaseOnClose = value;
}
/* Deprecated on macOS but still used by SDL and older applications. */
- (BOOL)isOneShot { return _oneShot; }
- (void)setOneShot:(BOOL)value { _oneShot = value; }
- (BOOL)canBecomeKeyWindow {
    return (_style & (NSWindowStyleMaskTitled | NSWindowStyleMaskResizable)) != 0;
}
- (BOOL)canBecomeMainWindow {
    return self.canBecomeKeyWindow;
}
- (BOOL)worksWhenModal { return NO; }
- (BOOL)preventsApplicationTerminationWhenModal { return !_allowsApplicationTerminationWhenModal; }
- (void)setPreventsApplicationTerminationWhenModal:(BOOL)value { _allowsApplicationTerminationWhenModal=!value; }
- (BOOL)isKeyWindow {
    return NSApp.keyWindow == self;
}
- (BOOL)isMainWindow {
    return NSApp.mainWindow == self;
}
- (BOOL)acceptsFirstResponder {
    return YES;
}
- (NSResponder *)firstResponder {
    return _first ?: self;
}
- (NSButtonCell *)defaultButtonCell { return _defaultButtonCell; }
- (void)setDefaultButtonCell:(NSButtonCell *)cell {
    if(cell && ![cell isKindOfClass:NSButtonCell.class])
        mineRaise(NSInvalidArgumentException,@"The default button must be a button cell");
    if(cell==_defaultButtonCell)return;
    NSButtonCell *previous=_defaultButtonCell;
    _defaultButtonCell=[cell retain];
    _defaultButtonKeyEquivalentDisabled=NO;
    [previous.controlView setNeedsDisplay:YES];
    [cell.controlView setNeedsDisplay:YES];
    [previous release];
}
- (void)enableKeyEquivalentForDefaultButtonCell { _defaultButtonKeyEquivalentDisabled=NO; }
- (void)disableKeyEquivalentForDefaultButtonCell { _defaultButtonKeyEquivalentDisabled=YES; }
- (void)mineButtonCellKeyEquivalentChanged:(NSButtonCell *)cell wasReturn:(BOOL)wasReturn {
    if(cell.controlView.window!=self)return;
    NSString *key=cell.keyEquivalent;
    if([key isEqual:@"\r"] || [key isEqual:@"\3"])self.defaultButtonCell=cell;
    else if(wasReturn && self.defaultButtonCell==cell)self.defaultButtonCell=nil;
}
- (BOOL)mineDefaultButtonCellIsEligible:(NSButtonCell *)cell {
    if(!cell || cell!=_defaultButtonCell || !cell.enabled || _closed)return NO;
    NSView *view=cell.controlView;
    if(!view || view.window!=self || view.hiddenOrHasHiddenAncestor)return NO;
    if([view isKindOfClass:NSControl.class] && ![(NSControl *)view isEnabled])return NO;
    NSResponder *focus=self.firstResponder;
    NSCell *focusedCell=[focus isKindOfClass:NSMatrix.class] ? [(NSMatrix *)focus selectedCell] :
        ([focus isKindOfClass:NSControl.class] ? [(NSControl *)focus cell] : nil);
    return ![focusedCell isKindOfClass:NSButtonCell.class] || focusedCell==cell;
}
- (BOOL)mineDefaultButtonHasKeyAppearance:(NSButtonCell *)cell {
    return self.visible && self.keyWindow && !_miniaturized && [self mineDefaultButtonCellIsEligible:cell];
}
- (BOOL)mineIsDefaultButtonKey:(NSEvent *)event {
    if(event.type!=NSEventTypeKeyDown)return NO;
    NSEventModifierFlags modifiers=event.modifierFlags &
        (NSEventModifierFlagShift|NSEventModifierFlagControl|NSEventModifierFlagOption|NSEventModifierFlagCommand);
    if(modifiers && modifiers!=NSEventModifierFlagControl)return NO;
    return event.keyCode==36 || event.keyCode==76 ||
        [event.charactersIgnoringModifiers isEqual:@"\r"] || [event.charactersIgnoringModifiers isEqual:@"\3"];
}
- (BOOL)minePerformDefaultButtonForEvent:(NSEvent *)event {
    return [self minePerformDefaultButtonForEvent:event requireActive:YES];
}
// Explicit performKeyEquivalent: calls (AppKit's key-equivalent entry point)
// do not depend on the window being visible or key; event dispatch already
// gates that before routing. The active-only form stays for keyDown/sendEvent.
- (BOOL)minePerformDefaultButtonForEvent:(NSEvent *)event requireActive:(BOOL)requireActive {
    NSButtonCell *cell=_defaultButtonCell;
    if(![self mineIsDefaultButtonKey:event] || _defaultButtonKeyEquivalentDisabled ||
       (requireActive && (!self.visible || !self.keyWindow)) ||
       _miniaturized || ![self mineDefaultButtonCellIsEligible:cell])return NO;
    NSView *view=cell.controlView;
    if([view isKindOfClass:NSButton.class] && [(NSButton *)view cell]==cell) {
        [(NSButton *)view performClick:self];return YES;
    }
    if(![view isKindOfClass:NSControl.class])return NO;
    NSControl *control=(NSControl *)view;
    if([control isKindOfClass:NSMatrix.class])[(NSMatrix *)control selectCell:cell];
    else {
        NSButtonType type=cell.buttonType;
        if(type==NSButtonTypeRadio)cell.state=NSControlStateValueOn;
        else if(type==NSButtonTypePushOnPushOff || type==NSButtonTypeToggle ||
                type==NSButtonTypeSwitch || type==NSButtonTypeOnOff)[cell setNextState];
    }
    [control sendAction:cell.action ?: control.action to:cell.target ?: control.target];return YES;
}
- (void)keyDown:(NSEvent *)event {
    // Ordinary Return reaches this fallback only if the responder chain has
    // not claimed it. Control-Return is routed here directly by sendEvent:.
    if([self minePerformDefaultButtonForEvent:event])return;
    // A text client gets ordinary keys first. Only an unhandled key that
    // reaches the window may activate an unmodified view/menu equivalent.
    if(self.visible && self.keyWindow &&
       !(event.modifierFlags&(NSEventModifierFlagCommand|NSEventModifierFlagControl))) {
        if([self performKeyEquivalent:event])return;
        if([NSApp.mainMenu performKeyEquivalent:event])return;
    }
    [super keyDown:event];
}
- (NSView *)initialFirstResponder {
    return _initial;
}
- (void)setInitialFirstResponder:(NSView *)view {
    _initial = view;
}
static void notifyViewFocus(NSResponder *responder) {
    if ([responder isKindOfClass:NSView.class])
        [NSNotificationCenter.defaultCenter postNotificationName:NSViewFocusDidChangeNotification object:responder];
}
- (BOOL)makeFirstResponder:(NSResponder *)responder {
    NSResponder *old = self.firstResponder;
    if (_resigning)
        return responder == nil && old == _resigning;
    if ([responder isKindOfClass:NSTextField.class])
        return [(NSTextField *)responder mineActivateEditor:self];
    NSResponder *next = responder ?: self;
    if (old == next)
        return YES;
    if ([next isKindOfClass:[NSView class]] && [(NSView *)next window] != self)
        return NO;
    NSTextField *endedField=[old isKindOfClass:NSTextView.class] ?
        [[(NSTextView *)old mineFieldOwner] retain] : nil;
    @try {
    _resigning = old;
    @try {
        if (![old resignFirstResponder])
            return NO;
    } @finally {
        _resigning = nil;
    }
    _first = self;
    if (responder && (!next.acceptsFirstResponder || ![next becomeFirstResponder])) {
        [_defaultButtonCell.controlView setNeedsDisplay:YES];
        notifyViewFocus(old);
        [endedField mineDidEndEditing];
        return NO;
    }
    _first = next;
    [_defaultButtonCell.controlView setNeedsDisplay:YES];
    notifyViewFocus(old);
    if (self.firstResponder == next) notifyViewFocus(next);
    // End-editing actions may move focus or close the window. Dispatch after
    // the responder transition is committed, outside the resigning guard.
    [endedField mineDidEndEditing];
    return YES;
    } @finally { [endedField release]; }
}
- (NSText *)fieldEditor:(BOOL)create forObject:(id)object {
    if ([object isKindOfClass:NSSecureTextField.class]) {
        if (!_secureEditor && create) {
            _secureEditor=[[MineSecureFieldEditor alloc] initWithFrame:NSZeroRect];
            _secureEditor.fieldEditor=YES;
        }
        return _secureEditor;
    }
    if (!_fieldEditor && create) {
        _fieldEditor = [[NSTextView alloc] initWithFrame:NSZeroRect];
        _fieldEditor.fieldEditor = YES;
    }
    return _fieldEditor;
}
- (void)endEditingFor:(id)object {
    NSResponder *editor=self.firstResponder;
    if ((editor==_fieldEditor || editor==_secureEditor) && (!object || [(NSView *)editor superview]==object))
        [self makeFirstResponder:nil];
}
- (void)becomeKeyWindow {
    BOOL wasMiniaturized=_miniaturized;
    _miniaturized=NO;self.viewsNeedDisplay=YES;
    if(wasMiniaturized)
        [NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidDeminiaturizeNotification object:self];
    [NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidBecomeKeyNotification
                                                      object:self];
}
- (void)resignKeyWindow {
    self.viewsNeedDisplay=YES;
    [NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidResignKeyNotification
                                                      object:self];
}
- (void)becomeMainWindow {
    self.viewsNeedDisplay = YES;
    [NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidBecomeMainNotification object:self];
}
- (void)resignMainWindow {
    self.viewsNeedDisplay = YES;
    [NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidResignMainNotification object:self];
}
- (void)makeKeyWindow {
    if(NSApp.hidden){if(self.canBecomeKeyWindow)[NSApp mineRememberHiddenKey:self];return;}
    if (self.canBecomeKeyWindow)
        [NSApp mineSetKey:self];
}
- (void)makeMainWindow {
    if(NSApp.hidden){_applicationWantsMain=self.canBecomeMainWindow;return;}
    if (self.canBecomeMainWindow)
        [NSApp mineSetMain:self];
}
- (void)mineApplicationHiddenChanged:(BOOL)hidden {
    if(hidden){
        BOOL visible=_visible,main=self.mainWindow;
        if(visible)[self orderWindow:NSWindowOut relativeTo:0];
        _applicationWantsVisible=visible;_applicationWantsMain=main;
    }else{
        BOOL visible=_applicationWantsVisible,main=_applicationWantsMain;
        _applicationWantsVisible=_applicationWantsMain=NO;
        if(visible&&!_closed){[self orderWindow:NSWindowAbove relativeTo:0];if(main)[self makeMainWindow];}
    }
}
- (void)mineApplicationActiveChanged:(BOOL)active {
    if (active) {
        if (_hiddenOnDeactivate && (!self.sheetParent || self.sheetParent.visible)) {
            _hiddenOnDeactivate = NO;
            [self orderWindow:NSWindowAbove relativeTo:0];
        }
    } else if (_hidesOnDeactivate && _visible && !_miniaturized) {
        [self orderWindow:NSWindowOut relativeTo:0];
        _hiddenOnDeactivate = YES;
    }
}
- (void)mineRestoreDeactivatedSheets {
    if (!_visible || !NSApp.active)
        return;
    NSWindow *below = self;
    for (NSWindow *sheet in self.sheets) {
        [sheet mineApplicationActiveChanged:YES];
        if (sheet.visible) {
            [sheet minePlaceSheetAbove:below];
            below.viewsNeedDisplay=YES;[below displayIfNeeded];
            below = sheet;
        }
    }
}
- (NSWindow *)parentWindow {return _childParent;}
- (void)setParentWindow:(NSWindow *)parent {_childParent=parent;}
- (NSArray *)childWindows {return _childWindows.count?[[_childWindows copy]autorelease]:nil;}
- (NSWindow *)mineRootChildWindow {NSWindow *root=self;while(root.parentWindow)root=root.parentWindow;return root;}
- (NSArray *)mineChildWindowOrdering {
    NSMutableArray *ordered=[NSMutableArray array];
    for(NSWindow *child in self.childWindows.reverseObjectEnumerator)
        if(child->_childPlacement==NSWindowAbove)[ordered addObjectsFromArray:[child mineChildWindowOrdering]];
    [ordered addObject:self];
    for(NSWindow *child in self.childWindows.reverseObjectEnumerator)
        if(child->_childPlacement==NSWindowBelow)[ordered addObjectsFromArray:[child mineChildWindowOrdering]];
    return ordered;
}
- (void)mineOrderChildFamily:(NSWindowOrderingMode)place relativeTo:(NSInteger)number {
    NSWindow *root=[self mineRootChildWindow],*relative=[NSApp windowWithWindowNumber:number];
    NSArray *family=[root mineChildWindowOrdering];
    if(relative && [family indexOfObjectIdenticalTo:relative]==NSNotFound) {
        NSArray *otherFamily=[[relative mineRootChildWindow]mineChildWindowOrdering];
        relative=place==NSWindowAbove?otherFamily.firstObject:otherFamily.lastObject;
    }
    [NSApp mineOrderWindowGroup:family root:root front:place==NSWindowAbove relativeTo:relative];
}
- (BOOL)mineDetachChild:(NSWindow *)child {
    if(!child||!_childWindows||[_childWindows indexOfObjectIdenticalTo:child]==NSNotFound)return NO;
    [self willChangeValueForKey:@"childWindows"];
    if(child.parentWindow==self)child.parentWindow=nil;
    [_childWindows removeObjectIdenticalTo:child];
    [self didChangeValueForKey:@"childWindows"];
    return YES;
}
- (void)mineHideWithParent {
    BOOL wanted=_applicationWantsVisible||_visible,previous=_hidingWithParent;
    _hidingWithParent=YES;
    @try {[self orderWindow:NSWindowOut relativeTo:0];}
    @finally {_hidingWithParent=previous;_applicationWantsVisible=wanted;}
}
- (void)mineUpdateChildHostPlacementRelativeTo:(NSWindow *)sibling {
    if(!_visible || self.sheetParent)return;
    NSWindow *parent=_childParent;
    if(parent&&!parent.visible){[self mineHideWithParent];return;}
    if(!parent&&!_hostOrdinaryChild)return;
    BOOL roleChanges=_hostOrdinaryChild!=(parent!=nil),key=self.keyWindow;
    // UI EGL borrows the host surface. Release it before replacing that role;
    // CGL/video owns separate surfaces which the host reattaches without
    // discarding its EGL contexts or texture contents.
    NSRect p=parent.frame;CGFloat x=parent?NSMinX(_frame)-NSMinX(p):0,y=parent?NSMaxY(p)-NSMaxY(_frame):0;
    if(!isfinite(x)||!isfinite(y)||x<INT_MIN||x>INT_MAX||y<INT_MIN||y>INT_MAX)
        mineRaise(NSInvalidArgumentException,@"Child-window position exceeds host coordinates");
    x=floor(x);y=floor(y);NSWindow *relative=sibling?:parent;
    if(!roleChanges&&_childHostPlacementValid&&_childHostParent==parent&&_childHostSibling==relative&&
       _childHostOrder==_childPlacement&&NSEqualPoints(_childHostPosition,NSMakePoint(x,y)))return;
    if(roleChanges&&_gpuUI){mine_ui_gpu_destroy(_gpuUI);_gpuUI=0;}
    if(mine_window_child_place(_number,parent.windowNumber,(int32_t)x,(int32_t)y,relative.windowNumber,_childPlacement==NSWindowAbove))
        mineRaise(NSInternalInconsistencyException,@"Could not attach or position a child window");
    _hostOrdinaryChild=parent!=nil;_childHostParent=parent;_childHostSibling=relative;
    _childHostOrder=_childPlacement;_childHostPosition=NSMakePoint(x,y);_childHostPlacementValid=YES;
    if(roleChanges) {
        for(NSWindow *child in self.childWindows)child->_childHostPlacementValid=NO;
        _mineSubmittedFrame=NO;mine_window_title(_number,_title.UTF8String);
        if(mine_window_set_opaque(_number,self.opaque)||mine_window_set_ignores_mouse(_number,_ignoresMouseEvents))
            mineRaise(NSInternalInconsistencyException,@"Could not restore child-window surface policy");
        [self mineUpdateWindowSizeLimits];[self mineRefreshBackingScale];self.viewsNeedDisplay=YES;[self displayIfNeeded];
        if(key)mine_window_activate(_number);
    }
    if(parent){parent.viewsNeedDisplay=YES;if(!parent->_positioningChildWindows&&!parent->_movingChildWindows)[parent displayIfNeeded];}
}
- (void)mineOrderChildSurfaces {
    if(_positioningChildWindows||_movingChildWindows)return;
    _positioningChildWindows=YES;
    @try {
        for(NSWindowOrderingMode place=NSWindowAbove;;place=NSWindowBelow) {
            NSWindow *relative=self;
            for(NSWindow *child in self.childWindows.reverseObjectEnumerator)if(child->_childPlacement==place&&child.visible) {
                [child mineUpdateChildHostPlacementRelativeTo:relative];[child mineOrderChildSurfaces];relative=child;
            }
            if(place==NSWindowBelow)break;
        }
    } @finally {_positioningChildWindows=NO;}
    if(_visible&&_childWindows.count)[self displayIfNeeded];
}
- (void)addChildWindow:(NSWindow *)child ordered:(NSWindowOrderingMode)place {
    if(![child isKindOfClass:NSWindow.class] || (place!=NSWindowAbove&&place!=NSWindowBelow))
        mineRaise(NSInvalidArgumentException,@"A child window requires a window and an above/below ordering");
    for(NSWindow *ancestor=self;ancestor;ancestor=ancestor.parentWindow)
        if(ancestor==child)mineRaise(NSInvalidArgumentException,@"Child windows cannot form a cycle");
    if(child.sheetParent)mineRaise(NSInvalidArgumentException,@"A document sheet already has its own attachment");
    [child retain];
    @try {
        NSWindow *previous=child.parentWindow;
        if(previous&&previous!=self)[previous mineDetachChild:child];
        [self willChangeValueForKey:@"childWindows"];
        if(!_childWindows)_childWindows=[NSMutableArray new];
        [_childWindows removeObjectIdenticalTo:child];[_childWindows addObject:child];
        child.parentWindow=self;child->_childPlacement=place;child->_applicationWantsVisible=YES;
        [self didChangeValueForKey:@"childWindows"];
        if(child.visible)[child mineUpdateChildHostPlacementRelativeTo:self];
        else if(self.visible)[child orderWindow:place relativeTo:self.windowNumber];
        [self mineOrderChildSurfaces];[self mineOrderChildFamily:place relativeTo:self.windowNumber];
    } @finally {[child release];}
}
- (void)removeChildWindow:(NSWindow *)child {
    [child retain];
    @try {if([self mineDetachChild:child])[child mineUpdateChildHostPlacementRelativeTo:nil];}
    @finally {[child release];}
}
- (void)mineSuspendEmptyWindowContent {
    if(!emptyWindowSize(_frame.size))return;
    if(_gpuUI){mine_ui_gpu_destroy(_gpuUI);_gpuUI=0;}
    if(_visible&&mine_window_present_scaled(_number,0,0,1,NULL))
        mineRaise(NSInternalInconsistencyException,@"Could not suspend empty-window content");
    _mineSubmittedFrame=NO;_submittedBytes=0;_retainedWidth=_retainedHeight=0;
    [self mineScheduleOcclusionChange];
    if(_childParent){_childParent.viewsNeedDisplay=YES;if(!_childParent->_movingChildWindows&&!_childParent->_positioningChildWindows)[_childParent displayIfNeeded];}
}
static void mineTraceWindow(NSWindow *w, const char *tag) {
    void *f[24]; int n = backtrace(f, 24); char **s = backtrace_symbols(f, n);
    fprintf(stderr, "mine: %s n=%ld lv=%ld sz=%gx%g t=%s", tag, (long)w.windowNumber, (long)w.level, NSWidth(w.frame), NSHeight(w.frame), w.title.UTF8String);
    for (int i = 0; i < n; i++) fprintf(stderr, " @%s", s[i]);
    fputc('\n', stderr); free(s);
}
- (int)mineOpenHostWindow {
    NSSize surfaceSize=windowSurfaceSize(_frame.size);
    if(_childParent&&_childParent.visible&&!self.sheetParent) {
        NSRect parent=_childParent.frame;
        CGFloat x=NSMinX(_frame)-NSMinX(parent),y=NSMaxY(parent)-NSMaxY(_frame);
        if(!isfinite(x)||!isfinite(y)||x<INT_MIN||x>INT_MAX||y<INT_MIN||y>INT_MAX)return -1;
        int status=mine_window_child_open(_number,_childParent.windowNumber,(int32_t)floor(x),(int32_t)floor(y),
            (int32_t)surfaceSize.width,(int32_t)surfaceSize.height,_childPlacement==NSWindowAbove);
        if(!status){_hostOrdinaryChild=YES;_childHostPlacementValid=NO;}return status;
    }
    if(self.sheetParent){
        NSWindow *parent=[self mineSheetPresentationParent];[self minePlaceSheetAbove:parent];NSPoint p=[self mineSheetTopLeft];
        return mine_window_sheet_open(_number,parent.windowNumber,(int32_t)floor(p.x),(int32_t)floor(p.y),(int32_t)surfaceSize.width,(int32_t)surfaceSize.height);
    }
    // A borderless panel positioned by an app near the last click is an
    // anchored surface on Wayland. A normal toplevel has no placement request.
    BOOL menuLevel = self.level == NSPopUpMenuWindowLevel;
    BOOL floatingPanel = self.level == NSFloatingWindowLevel && !self.opaque &&
        (_style & NSWindowStyleMaskUtilityWindow) && [self isKindOfClass:NSPanel.class];
    if ((menuLevel || floatingPanel) && !(_style & NSWindowStyleMaskTitled) && !self.ignoresMouseEvents) {
        NSInteger pointerWindow = mine_window_pointer_focused_window();
        NSWindow *parent = NSApp.currentEvent.window;
        if (!parent && pointerWindow == lastPointerPressWindow && monotonicSeconds() - lastPointerPressTime < 1)
            parent = [NSApp windowWithWindowNumber:pointerWindow];
        if (!parent && menuLevel) parent = NSApp.keyWindow;
        if (parent.visible && parent != self && (menuLevel || NSPointInRect(mineAppKitMouseLocation(), NSInsetRect(_frame, -48, -48)))) {
            NSRect frame = parent.frame;
            CGFloat x = floor(NSMinX(_frame)-NSMinX(frame)), y = floor(NSMaxY(frame)-NSMaxY(_frame));
            if (isfinite(x) && isfinite(y) && fabs(x) <= INT_MAX/2 && fabs(y) <= INT_MAX/2) {
                struct mine_window_popup_options options = {0};
                options.width = (int32_t)ceil(NSWidth(_frame));
                options.height = (int32_t)ceil(NSHeight(_frame));
                options.anchor_width = options.anchor_height = 1;
                options.anchor_x = (int32_t)MAX(0, MIN(x, ceil(NSWidth(frame))-1));
                options.anchor_y = (int32_t)MAX(0, MIN(y, ceil(NSHeight(frame))-1));
                options.offset_x = (int32_t)x - options.anchor_x;
                options.offset_y = (int32_t)y - options.anchor_y;
                options.anchor = MINE_POPUP_TOP_LEFT;
                options.gravity = MINE_POPUP_BOTTOM_RIGHT;
                options.constraint_adjustment = MINE_POPUP_SLIDE_X | MINE_POPUP_SLIDE_Y;
                if (!mine_window_popup_open(_number, parent.windowNumber, &options)) {
                    _hostTransientParent = parent;
                    return 0;
                }
            }
        }
    }
    int result = mine_window_open(_number,(int32_t)surfaceSize.width,(int32_t)surfaceSize.height,_title.UTF8String);
    if (!result) {
        // xdg-shell must know the relation before the first content buffer,
        // including when an active modal window is shown again.
        NSWindow *owner = [self mineModalPresentationParent];
        if (owner.visible) mine_window_parent(_number, owner.windowNumber);
    }
    return result;
}
- (NSWindow *)mineTransientParent { return _childParent ?: _hostTransientParent; }
- (void)mineCloseHostWindow {
    mineTraceWindow(self, "close-host");
    extern int mine_ui_gpu_window_close(mine_ui_gpu_handle,int64_t) __attribute__((weak_import));
    if(_gpuUI) {
        mine_ui_gpu_handle handle=_gpuUI;_gpuUI=0;
        if(mine_ui_gpu_window_close && !mine_ui_gpu_window_close(handle,_number))return;
        mine_ui_gpu_destroy(handle);
    }
    mine_window_close(_number);
}
- (void)orderWindow:(NSWindowOrderingMode)place relativeTo:(NSInteger)other {
    [self retain];
    @try {
    if (!NSThread.isMainThread)
        mineRaise(NSInternalInconsistencyException, @"Windows must be ordered on the main thread");
    _hiddenOnDeactivate = NO;
    if(place!=NSWindowOut && NSApp.hidden){
        _applicationWantsVisible=YES;_closed=NO;
        [self mineOrderChildFamily:place relativeTo:other];return;
    }
    if (place == NSWindowOut) {
        if(_childParent&&!_hidingWithParent)[_childParent mineDetachChild:self];
        for(NSWindow *child in self.childWindows)[child mineHideWithParent];
        _applicationWantsVisible=_applicationWantsMain=NO;
        [self mineCancelGestureSequences];
        mineMenuOwnerHidden(self);
        [(NSButtonCell *)_hoveredButton.cell mineSetPointerInside:NO];_hoveredButton=nil;
        BOOL wasVisible = _visible;
        if (_visible) {
            [_content mineVisibility:NO will:YES];
            [_titlebarAccessoryRoot mineVisibility:NO will:YES];
            [self mineCloseHostWindow];
        }
        _hostTransientParent = nil;
        _hostOrdinaryChild=NO;_childHostPlacementValid=NO;
        _visible = NO;
        _inLiveResize = NO;
        _mineSubmittedFrame=NO;
        _submittedBytes=0;
        [self mineScheduleOcclusionChange];
        if (wasVisible) {
            [_content mineVisibility:NO will:NO];
            [_titlebarAccessoryRoot mineVisibility:NO will:NO];
        }
        if (self.keyWindow)
            [NSApp mineSetKey:nil];
        if (self.mainWindow)
            [NSApp mineSetMain:nil];
        return;
    }
    if(_childParent&&!_childParent.visible){_applicationWantsVisible=YES;_closed=NO;return;}
    if (!_visible) {
        mineTraceWindow(self, "open");
        [self mineLayoutWindowChrome];
        windowSurfaceSize(_frame.size);
        if ([self mineOpenHostWindow])
            mineRaise(NSInternalInconsistencyException, @"Could not open an xdg-shell window");
        [_content mineVisibility:YES will:YES];
        [_titlebarAccessoryRoot mineVisibility:YES will:YES];
        _visible = YES;
        _closed = NO;
        _dirty = YES;
        @try {
            if(!self.opaque && mine_window_set_opaque(_number,NO))
                mineRaise(NSInternalInconsistencyException,@"Could not set window opacity policy");
            if(_ignoresMouseEvents && mine_window_set_ignores_mouse(_number,YES))
                mineRaise(NSInternalInconsistencyException,@"Could not set the window input region");
            [self mineUpdateWindowSizeLimits];
            [NSApp mineAttachDisplay];
            [self mineRefreshBackingScale];
            if(emptyWindowSize(_frame.size))[self mineSuspendEmptyWindowContent];
            [self display];
            [_content mineVisibility:YES will:NO];
            [_titlebarAccessoryRoot mineVisibility:YES will:NO];
        } @catch (id error) {
            [self mineCloseHostWindow];
            _hostTransientParent = nil;
            _visible = NO;
            @throw;
        }
    }
    _applicationWantsVisible=YES;
    for(NSWindow *child in self.childWindows)if(child->_applicationWantsVisible&&!child.visible)
        [child orderWindow:child->_childPlacement relativeTo:_number];
    [self mineOrderChildFamily:place relativeTo:other];[self mineOrderChildSurfaces];
    if(_title.length)[NSApp addWindowsItem:self title:_title filename:NO];
    [self mineRestoreDeactivatedSheets];

    } @finally {[self release];}
}
- (void)orderFront:(id)sender {
    if((_style & NSWindowStyleMaskDocModalWindow) && !self.sheetParent)
        self.styleMask=_style & ~NSWindowStyleMaskDocModalWindow;
    [self orderWindow:NSWindowAbove relativeTo:0];
}
- (void)orderFrontRegardless {
    [self orderFront:nil];
}
- (void)update {
    [self displayIfNeeded];
    [NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidUpdateNotification object:self];
}
- (void)orderOut:(id)sender {
    [self mineClearToolTip];
    [self orderWindow:NSWindowOut relativeTo:0];
}
- (void)makeKeyAndOrderFront:(id)sender {
    [self orderFront:sender];
    [self makeKeyWindow];
    [self makeMainWindow];
    if (_initial && self.firstResponder == self)
        [self makeFirstResponder:_initial];
}
- (void)performClose:(id)sender {
    if ([_delegate respondsToSelector:@selector(windowShouldClose:)] &&
        ![_delegate windowShouldClose:self])
        return;
    [self close];
}
- (void)close {
    if (_closed)
        return;
    _closed = YES;
    mineDraggingWindowClosed(self);
    if(_frameAutosaveName.length)[self saveFrameUsingName:_frameAutosaveName];
    [NSApp removeWindowsItem:self];
    [NSApp mineClosingModalWindow:self];
    [self mineCloseSheets];
    [NSNotificationCenter.defaultCenter postNotificationName:NSWindowWillCloseNotification
                                                      object:self];
    [self orderOut:nil];
    if (_releaseOnClose)
        [self autorelease];
}
- (void)mineClearLeftMouseCapture {
    _captured[0]=nil;
    MineGestureSequence *sequence = _gestureSequences[0];
    _gestureSequences[0] = nil;
    [sequence cancel]; [sequence release];
}
- (void)mineCancelGestureSequences {
    for (NSUInteger button=0; button<3; ++button) {
        MineGestureSequence *sequence = _gestureSequences[button];
        _gestureSequences[button] = nil;
        [sequence cancel]; [sequence release];
    }
}
- (BOOL)viewsNeedDisplay {
    return _dirty;
}
- (NSRect)convertRectToScreen:(NSRect)rect {
    rect.origin.x+=_frame.origin.x;rect.origin.y+=_frame.origin.y;
    return rect;
}
- (NSRect)convertRectFromScreen:(NSRect)rect {
    rect.origin.x-=_frame.origin.x;rect.origin.y-=_frame.origin.y;
    return rect;
}
- (NSPoint)convertPointFromScreen:(NSPoint)point {
    return [self convertRectFromScreen:(NSRect){point, NSZeroSize}].origin;
}
- (NSPoint)convertPointToScreen:(NSPoint)point {
    return [self convertRectToScreen:(NSRect){point, NSZeroSize}].origin;
}
- (NSPoint)mouseLocationOutsideOfEventStream {
    @synchronized(NSWindow.class) {
        return havePointerLocation ? [self convertRectFromScreen:(NSRect){lastPointerOnScreen, NSZeroSize}].origin : NSZeroPoint;
    }
}
- (void)mineInvalidateView:(NSView *)view rect:(NSRect)rect {
    // A pending explicit window invalidation already covers all of its views.
    if (_dirty && !_damageKnown) return;
    NSRect region = [view convertRect:rect toView:nil];
    if (!isfinite(NSMinX(region)) || !isfinite(NSMinY(region)) ||
        !isfinite(NSMaxX(region)) || !isfinite(NSMaxY(region))) {
        [self setViewsNeedDisplay:YES];
        return;
    }
    _damage = _dirty ? NSUnionRect(_damage, region) : region;
    _damageKnown = YES;
    _dirty = YES;
    if (_visible) [NSApp mineScheduleDisplay];
}
- (void)setViewsNeedDisplay:(BOOL)flag {
    _damageKnown = NO;
    _dirty = flag;
    if (flag && _visible)
        [NSApp mineScheduleDisplay];
}
- (void)displayIfNeeded {
    if (_keyViewLoopDirty) [self recalculateKeyViewLoop];
    if (!_dirty || _displaying) return;
    BOOL previous = _displayInvalidatedOnly;
    _displayInvalidatedOnly = YES;
    @try { [self display]; }
    @finally { _displayInvalidatedOnly = previous; }
}
- (void)disableScreenUpdatesUntilFlush {
    // All views (including the OpenGL snapshot) enter one offscreen bitmap;
    // display commits that complete bitmap atomically to Wayland.
    [self setViewsNeedDisplay:YES];
}
- (void)display {
    BOOL traceInput=getenv("MINE_TRACE_INPUT")!=NULL;

    double drawStart=traceInput ? monotonicSeconds() : 0;
    double layoutDone=drawStart,rasterStart=drawStart,rasterDone=drawStart,presentStart=drawStart;
    if (mineScreenUpdatesDisabled()) {
        _damageKnown=NO;
        _dirty=YES;
        return;
    }
    if (_displaying || NSIsEmptyRect(self.contentLayoutRect))
        return;
    [_content layoutSubtreeIfNeeded];
    [_toolbar validateVisibleItems];
    [_toolbar mineLayout];
    [_toolbarView layoutSubtreeIfNeeded];
    [self mineLayoutWindowChrome];
    if(traceInput)layoutDone=monotonicSeconds();
    NSSize logical = pixelSize(_frame.size);
    // Wayland's integer buffer scale preserves logical layout and input units.
    // Rasterize the whole UI at that density instead of enlarging a 1x bitmap.
    CGFloat backing = self.backingScaleFactor;
    int scale = isfinite(backing) && backing >= 1 && backing <= 8 ? (int)ceil(backing) : 1;
    NSSize s = pixelSize(NSMakeSize(logical.width * scale, logical.height * scale));
    NSUInteger w = (NSUInteger)s.width, h = (NSUInteger)s.height;
    uint32_t *pixels = NULL;
    uint32_t *warped = NULL;
    uint32_t *unowned = NULL;
    MineWindowWarp warp;
    @synchronized (self) { warp=_windowWarp; }
    NSRect damage = NSIntersectionRect(_damage, (NSRect){NSZeroPoint, logical});
    // Include the entire physical pixel at each edge for fractional coordinates.
    if (!NSIsEmptyRect(damage)) {
        CGFloat left = floor(NSMinX(damage)*scale), bottom = floor(NSMinY(damage)*scale);
        CGFloat right = ceil(NSMaxX(damage)*scale), top = ceil(NSMaxY(damage)*scale);
        damage = NSMakeRect(left/scale, bottom/scale, (right-left)/scale, (top-bottom)/scale);
    }
    BOOL regionKnown = _displayInvalidatedOnly && _dirty && _damageKnown;
    _damageKnown = NO;
    _displaying = YES;
    _dirty = NO;
    NSGraphicsContext *old = [NSGraphicsContext.currentContext retain];
    @try {
        // Resolve the window background only after the destination context
        // knows this window's content view. Dynamic system colors otherwise
        // resolve against whatever appearance the caller left current.
        uint32_t background = 0;
        const char *gpuSetting=getenv("MINE_GPU_UI");
        // An explicit display before ordering still runs every view's drawRect:.
        // An offscreen target keeps that drawing on the GPU without mapping an xdg
        // window or publishing an occlusion change. A later order draws anew.
        BOOL offscreen = !_visible || (_alphaValue == 0 && !_mineSubmittedFrame);
        if (_gpuUI && _gpuUIOffscreen != offscreen) {
            mine_ui_gpu_destroy(_gpuUI);
            _gpuUI = 0;
        }
        BOOL drawable = offscreen ? !_gpuOffscreenUnavailable
                                  : !_gpuUIUnavailable && _alphaValue == 1 && !warp.active;
        if ((!gpuSetting || strcmp(gpuSetting,"0")) && drawable) {
            BOOL regional = regionKnown && _gpuUI && _retainedWidth == w && _retainedHeight == h;
            _retainedWidth = _retainedHeight = 0;
            if (!_gpuUI) {
                _gpuUI = offscreen ? mine_ui_gpu_create((uint32_t)w,(uint32_t)h,4)
                                   : mine_ui_gpu_window_create(_number,(uint32_t)logical.width,
                                                               (uint32_t)logical.height,scale,4);
                _gpuUIOffscreen = offscreen;
            }
            NSGraphicsContext *gpu=nil;
            if (_gpuUI && !(offscreen ? mine_ui_gpu_resize(_gpuUI,(uint32_t)w,(uint32_t)h)
                                      : mine_ui_gpu_window_resize(_gpuUI,(uint32_t)logical.width,
                                                                  (uint32_t)logical.height,scale))) {
                gpu=[NSGraphicsContext mineContextWithGPU:_gpuUI width:w height:h backingScale:scale];
                [NSGraphicsContext setCurrentContext:gpu];
                [gpu mineSetView:_content];
            }
            if(gpu) background = self.backgroundColor.minePixel;
            if (gpu && !(regional ? mine_ui_gpu_begin_region(_gpuUI, background,
                    (int)llround(NSMinX(damage)*scale), (int)h-(int)llround(NSMaxY(damage)*scale),
                    (int)llround(NSMaxX(damage)*scale), (int)h-(int)llround(NSMinY(damage)*scale))
                    : mine_ui_gpu_begin(_gpuUI,background))) {
                if(traceInput)rasterStart=monotonicSeconds();
                BOOL batching=NO;
                const char *batchSetting=getenv("MINE_GPU_DRAW_BATCH");
                BOOL useBatch=!batchSetting || strcmp(batchSetting,"0");
                if(useBatch) {
                    if(mine_ui_gpu_batch_begin(_gpuUI)) [gpu mineRequireCPU:@"GPU draw batch unavailable"];
                    else batching=YES;
                }
                @try {
                    if(!gpu.mineGPUFailure) {
                        const NSRect *region = regional ? &damage : NULL;
                        [_content mineDrawTreeInContext:gpu windowDamage:region];
                        [_toolbarView mineDrawTreeInContext:gpu windowDamage:region];
                        [_titlebarView mineDrawTreeInContext:gpu windowDamage:region];
                        [_titlebarAccessoryRoot mineDrawTreeInContext:gpu windowDamage:region];
                        [self mineDrawToolTip:gpu];
                        mineDrawActiveDragPreview(self,gpu);
                    }
                    if(batching && !gpu.mineGPUFailure) {
                        int failed=mine_ui_gpu_batch_end(_gpuUI);
                        batching=NO;
                        if(failed) [gpu mineRequireCPU:@"GPU draw batch replay failed"];
                    }
                } @finally {
                    if(batching) mine_ui_gpu_batch_cancel(_gpuUI);
                }
                if(traceInput)rasterDone=monotonicSeconds();
                if(!gpu.mineGPUFailure) {
                    if(traceInput)presentStart=monotonicSeconds();
                    // A pending sheet offset must land with the frame that has
                    // the matching size; publishing an old-sized buffer at the
                    // new centring offset would visibly jump.
                    if(![self mineSheetFramePublishable]) { _retainedWidth=w;_retainedHeight=h;_dirty=YES; return; }
                    [self mineApplyPendingSheetPlacement];
                    if (offscreen || !mine_ui_gpu_window_present(_gpuUI)) {
                        _retainedWidth = w; _retainedHeight = h;
                        if (!offscreen) { _mineSubmittedFrame=YES; _submittedBytes=4*w*h; }
                        return;
                    }
                    [gpu mineRequireCPU:@"GPU window presentation failed"];
                }
                if(getenv("MINE_TRACE_GPU_UI"))fprintf(stderr,"mine: GPU UI fallback window=%ld reason=%s\n",(long)_number,gpu.mineGPUFailure.UTF8String);
            } else if(getenv("MINE_TRACE_GPU_UI"))fprintf(stderr,"mine: GPU UI target unavailable window=%ld\n",(long)_number);
            // Redraw the entire frame through the existing bitmap renderer.
            // Unsupported effects must retain their appearance, never vanish.
            if(_gpuUI){mine_ui_gpu_destroy(_gpuUI);_gpuUI=0;}
            if(offscreen)_gpuOffscreenUnavailable=YES;
            else _gpuUIUnavailable=YES;
        }
        if(_gpuUI){mine_ui_gpu_destroy(_gpuUI);_gpuUI=0;}
        pixels=unowned=mineAlloc(w*h,sizeof(*pixels));
        NSGraphicsContext *c = [NSGraphicsContext mineContextWithPixels:pixels width:w height:h backingScale:scale];
        unowned=NULL;
        [NSGraphicsContext setCurrentContext:c];
        [c mineSetView:_content];
        background = self.backgroundColor.minePixel;
        for(NSUInteger i=0;i<w*h;i++)pixels[i]=background;
        if(traceInput)rasterStart=monotonicSeconds();
        [_content mineDrawTreeInContext:c];
        [_toolbarView mineDrawTreeInContext:c];
        [_titlebarView mineDrawTreeInContext:c];
        [_titlebarAccessoryRoot mineDrawTreeInContext:c];
        [self mineDrawToolTip:c];
        mineDrawActiveDragPreview(self,c);
        if (warp.active) {
            warped=mineAlloc(w*h,sizeof(*warped));
            warpBitmap(warp,_frame,scale,pixels,warped,w,h);
            pixels=warped;
        }
        if(traceInput)rasterDone=monotonicSeconds();
        if (_alphaValue < 1) {
            unsigned weight = (unsigned)(_alphaValue * 256 + .5);
            for (NSUInteger i = 0; i < w * h; ++i)
                pixels[i] = mineMixPixels(0, pixels[i], weight);
        }
        if(traceInput)presentStart=monotonicSeconds();
        // Keep normal layout/drawing for an initially transparent window, but
        // do not map its host role merely to submit a transparent first frame.
        // After any submitted frame, alpha zero must still erase that frame.
        if (_visible && (_alphaValue>0 || _mineSubmittedFrame)) {
            if(![self mineSheetFramePublishable]){_dirty=YES;[_content setNeedsDisplay:YES];return;}
            [self mineApplyPendingSheetPlacement];
            if(mine_window_present_scaled(_number,(int)logical.width,(int)logical.height,scale,pixels))
                mineRaise(NSInternalInconsistencyException,@"Could not present the window bitmap");
            _mineSubmittedFrame=YES;
            _submittedBytes=4*w*h;
        }
    } @finally {
        free(unowned);
        free(warped);
        [NSGraphicsContext setCurrentContext:old];
        [old release];
        _displaying = NO;
        [self mineScheduleOcclusionChange];
        if(traceInput) {
            double drawDone=monotonicSeconds();
            fprintf(stderr,"mine: paint window=%ld logical=%gx%g physical=%lux%lu ms=%.3f layout=%.3f setup=%.3f raster=%.3f present=%.3f uptime=%.6f\n",
                (long)_number,logical.width,logical.height,(unsigned long)w,(unsigned long)h,
                (drawDone-drawStart)*1000,(layoutDone-drawStart)*1000,
                (rasterStart-layoutDone)*1000,(rasterDone-rasterStart)*1000,
                (drawDone-presentStart)*1000,drawDone);
        }
    }
}
- (CGImageRef)mineQuartzCopyImage {
    if (_closed || _displaying || NSIsEmptyRect(self.contentLayoutRect)) return NULL;
    [_content layoutSubtreeIfNeeded];
    [_toolbar validateVisibleItems];
    [_toolbar mineLayout];
    [_toolbarView layoutSubtreeIfNeeded];
    [self mineLayoutWindowChrome];
    CGFloat backing=self.backingScaleFactor;
    int scale=isfinite(backing)&&backing>=1&&backing<=8?(int)ceil(backing):1;
    NSSize logical=_frame.size;
    if (!isfinite(logical.width)||!isfinite(logical.height)||logical.width<=0||logical.height<=0) return NULL;
    NSSize s=NSMakeSize(ceil(logical.width)*scale,ceil(logical.height)*scale);
    NSUInteger w=(NSUInteger)s.width,h=(NSUInteger)s.height;
    if (!w||!h||h>SIZE_MAX/w) return NULL;
    uint32_t *pixels=(uint32_t *)calloc(w*h,sizeof(*pixels));
    if (!pixels) return NULL;
    uint32_t *warped=NULL;
    MineWindowWarp warp;
    @synchronized (self) { warp=_windowWarp; }
    BOOL owned=YES;
    NSGraphicsContext *old=[NSGraphicsContext.currentContext retain];
    @try {
        NSGraphicsContext *c=[NSGraphicsContext mineContextWithBorrowedPixels:pixels width:w height:h backingScale:scale];
        [NSGraphicsContext setCurrentContext:c];
        [c mineSetView:_content];
        uint32_t background=self.backgroundColor.minePixel;
        for (NSUInteger i=0;i<w*h;i++) pixels[i]=background;
        [_content mineDrawTreeInContext:c];
        [_toolbarView mineDrawTreeInContext:c];
        [_titlebarView mineDrawTreeInContext:c];
        [_titlebarAccessoryRoot mineDrawTreeInContext:c];
        if (warp.active) {
            warped=malloc(w*h*sizeof(*warped));
            if (!warped) return NULL;
            warpBitmap(warp,_frame,scale,pixels,warped,w,h);
        }
        uint32_t *result=warped ?: pixels;
        if (_alphaValue<1) {
            unsigned weight=(unsigned)(_alphaValue*256+.5);
            for (NSUInteger i=0;i<w*h;++i) result[i]=mineMixPixels(0,result[i],weight);
        }
        if (warped) warped=NULL;
        else owned=NO;
        return mine_cgimage_from_bitmap(result,w,h);
    } @finally {
        [NSGraphicsContext setCurrentContext:old];
        [old release];
        if (owned) free(pixels);
        free(warped);
    }
}
- (void)mineClearToolTip {
    [_toolTipTimer invalidate]; [_toolTipTimer release]; _toolTipTimer=nil;
    _toolTipView=nil;
    if (_visibleToolTip) {
        [_visibleToolTip release]; _visibleToolTip=nil;
        self.viewsNeedDisplay=YES;
    }
}
- (void)mineShowToolTip:(NSTimer *)timer {
    [_toolTipTimer release]; _toolTipTimer=nil;
    if (!_visible || _toolTipView.window!=self) return;
    for (NSView *view=_toolTipView;view;view=view.superview) {
        NSString *text=[view mineToolTipAtWindowPoint:_toolTipPoint];
        if (text.length) { _visibleToolTip=[text copy]; self.viewsNeedDisplay=YES; break; }
    }
}
- (void)mineDrawToolTip:(NSGraphicsContext *)context {
    if (!_visibleToolTip) return;
    CTFrameRef textFrame=NULL;
    [context saveGraphicsState];
    @try {
        [context mineSetView:nil];
        NSFont *font=[NSFont systemFontOfSize:11];
        NSDictionary *attrs=@{NSFontAttributeName:font,NSForegroundColorAttributeName:NSColor.labelColor};
        CGFloat textWidth=fmax(1,fmin(400,_frame.size.width-12));
        NSAttributedString *text=[[[NSAttributedString alloc] initWithString:_visibleToolTip attributes:attrs] autorelease];
        CTFramesetterRef setter=CTFramesetterCreateWithAttributedString((CFAttributedStringRef)text);
        CGPathRef bounds=CGPathCreateWithRect(NSMakeRect(0,0,textWidth,fmax(1,_frame.size.height-6)),NULL);
        if(setter && bounds)textFrame=CTFramesetterCreateFrame(setter,CFRangeMake(0,0),bounds,NULL);
        CGPathRelease(bounds);if(setter)CFRelease(setter);
        NSArray *lines=textFrame?(id)CTFrameGetLines(textFrame):nil;
        if(!lines.count)return;
        CGFloat widest=0,lineHeight=ceil(font.ascender-font.descender+font.leading);
        for(id line in lines)widest=fmax(widest,CTLineGetTypographicBounds((CTLineRef)line,NULL,NULL,NULL));
        CGFloat width=fmin(ceil(widest)+12,_frame.size.width),height=fmin(lineHeight*lines.count+6,_frame.size.height);
        CGFloat x=fmax(0,fmin(_toolTipPoint.x+10,_frame.size.width-width));
        CGFloat y=fmax(0,fmin(_toolTipPoint.y-height-5,_frame.size.height-height));
        NSRect rect=NSMakeRect(x,y,width,height);
        NSBezierPath *path=[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(rect,.5,.5) xRadius:4 yRadius:4];
        [NSColor.controlBackgroundColor setFill]; [path fill];
        [NSColor.separatorColor setStroke]; [path stroke];
        NSRectClip(rect);
        NSUInteger index=0;
        for(id line in lines) {
            CFRange span=CTLineGetStringRange((CTLineRef)line);
            NSString *part=[_visibleToolTip substringWithRange:NSMakeRange(span.location,span.length)];
            while(part.length && [NSCharacterSet.newlineCharacterSet characterIsMember:[part characterAtIndex:part.length-1]])
                part=[part substringToIndex:part.length-1];
            [part drawInRect:NSMakeRect(x+6,NSMaxY(rect)-3-lineHeight*(++index),fmax(0,width-12),lineHeight) withAttributes:attrs];
        }
    } @finally { if(textFrame)CFRelease(textFrame);[context restoreGraphicsState]; }
}
- (NSEvent *)currentEvent { return NSApp.currentEvent; }
- (NSEvent *)nextEventMatchingMask:(NSEventMask)mask {
    return [self nextEventMatchingMask:mask untilDate:NSDate.distantFuture
                               inMode:NSEventTrackingRunLoopMode dequeue:YES];
}
- (NSEvent *)nextEventMatchingMask:(NSEventMask)mask
                         untilDate:(NSDate *)expiration
                            inMode:(NSRunLoopMode)mode
                           dequeue:(BOOL)dequeue {
    return [NSApp nextEventMatchingMask:mask untilDate:expiration inMode:mode dequeue:dequeue];
}
- (void)postEvent:(NSEvent *)event atStart:(BOOL)front { [NSApp postEvent:event atStart:front]; }
- (void)discardEventsMatchingMask:(NSEventMask)mask beforeEvent:(NSEvent *)event {
    [NSApp discardEventsMatchingMask:mask beforeEvent:event];
}
- (void)sendEvent:(NSEvent *)e { [self mineSendEvent:e recognizeGestures:YES]; }
- (void)mineSendEvent:(NSEvent *)e recognizeGestures:(BOOL)recognizeGestures {
    NSResponder *hit = [_titlebarAccessoryRoot hitTest:e.locationInWindow] ?: [_titlebarView hitTest:e.locationInWindow] ?: [_toolbarView hitTest:e.locationInWindow] ?: [_content hitTest:e.locationInWindow] ?: self;
    if (e.type==NSEventTypeMouseMoved || e.type==NSEventTypeMouseEntered) {
        NSView *view=[hit isKindOfClass:NSView.class] ? (id)hit : nil;
        CGFloat dx=e.locationInWindow.x-_toolTipPoint.x,dy=e.locationInWindow.y-_toolTipPoint.y;
        if (view!=_toolTipView || dx*dx+dy*dy>16) {
            [self mineClearToolTip];
            if (view) {
                _toolTipView=view; _toolTipPoint=e.locationInWindow;
                _toolTipTimer=[[NSTimer scheduledTimerWithTimeInterval:.65 target:self selector:@selector(mineShowToolTip:)
                                                              userInfo:nil repeats:NO] retain];
            }
        }
    } else if (_toolTipView || _visibleToolTip) [self mineClearToolTip];
    BOOL trackingHandled=[self mineDispatchTrackingEvent:e ordinaryRecipient:hit];
    if (getenv("MINE_TRACE_INPUT")) {
        if (e.type == NSEventTypeLeftMouseDown) {
            traceDraggedEvents = 0;
            traceDragWindow = _number;
            traceDragStarted = monotonicSeconds();
        } else if (e.type == NSEventTypeLeftMouseDragged && _number == traceDragWindow) {
            traceDraggedEvents++;
        } else if (e.type == NSEventTypeLeftMouseUp && _number == traceDragWindow) {
            fprintf(stderr, "mine: pointer drags=%lu window=%ld seconds=%.3f\n",
                    traceDraggedEvents, (long)_number, monotonicSeconds() - traceDragStarted);
        }
    }
    if (getenv("MINE_TRACE_INPUT") &&
        (e.type == NSEventTypeLeftMouseDown || e.type == NSEventTypeLeftMouseUp)) {
        NSRect rect=[hit isKindOfClass:NSView.class] ? [(NSView *)hit convertRect:[(NSView *)hit bounds] toView:nil] : NSZeroRect;
        double dispatchTime=monotonicSeconds();
        fprintf(stderr,"mine: pointer type=%lu window=%ld point=%.3f,%.3f size=%.3f,%.3f hit=%s rect=%.3f,%.3f,%.3f,%.3f queue-ms=%.3f uptime=%.6f\n",
            (unsigned long)e.type,(long)_number,e.locationInWindow.x,e.locationInWindow.y,
            _frame.size.width,_frame.size.height,NSStringFromClass(hit.class).UTF8String,
            rect.origin.x,rect.origin.y,rect.size.width,rect.size.height,
            (dispatchTime-e.timestamp)*1000,dispatchTime);
    }
    if((e.type>=NSEventTypeLeftMouseDown && e.type<=NSEventTypeMouseExited) ||
       e.type==NSEventTypeScrollWheel || (e.type>=NSEventTypeOtherMouseDown && e.type<=NSEventTypeOtherMouseDragged)) {
        NSView *view=[hit isKindOfClass:NSView.class] ? (NSView *)hit : nil;
        if(e.type==NSEventTypeMouseExited)view=nil;
        while(view && ![view isKindOfClass:NSButton.class])view=view.superview;
        NSButton *button=(NSButton *)view;
        if(button!=_hoveredButton) {
            [(NSButtonCell *)_hoveredButton.cell mineSetPointerInside:NO];
            _hoveredButton=button;[(NSButtonCell *)button.cell mineSetPointerInside:YES];
        }
    }
    BOOL moved = e.type == NSEventTypeMouseMoved || e.type == NSEventTypeLeftMouseDragged ||
                 e.type == NSEventTypeRightMouseDragged || e.type == NSEventTypeOtherMouseDragged;
    if (moved) [NSCursor setHiddenUntilMouseMoves:NO];
    if (moved || e.type == NSEventTypeMouseEntered) {
        NSCursor *cursor = [hit isKindOfClass:NSView.class]
                               ? [(NSView *)hit mineCursorAtWindowPoint:e.locationInWindow] : nil;
        [(cursor ?: NSCursor.arrowCursor) set];
    }
    if (recognizeGestures) {
        NSInteger index = -1;
        BOOL down = NO, up = NO;
        switch (e.type) {
            case NSEventTypeLeftMouseDown: mineResetPressureConfiguration();down = YES; index = 0; break;
            case NSEventTypeLeftMouseDragged: index = 0; break;
            case NSEventTypeLeftMouseUp: up = YES; index = 0; break;
            case NSEventTypePressure: index=0;break;
            case NSEventTypeRightMouseDown: down = YES; index = 1; break;
            case NSEventTypeRightMouseDragged: index = 1; break;
            case NSEventTypeRightMouseUp: up = YES; index = 1; break;
            case NSEventTypeOtherMouseDown: down = YES; index = 2; break;
            case NSEventTypeOtherMouseDragged: index = 2; break;
            case NSEventTypeOtherMouseUp: up = YES; index = 2; break;
        }
        if (index >= 0) {
            if (down) {
                MineGestureSequence *old = _gestureSequences[index];
                _gestureSequences[index] = nil;
                [old cancel]; [old release];
                NSView *view = [hit isKindOfClass:NSView.class] ? (NSView *)hit : nil;
                _gestureSequences[index] = [[MineGestureSequence alloc] initWithView:view initialEvent:e];
            }
            MineGestureSequence *sequence = [_gestureSequences[index] retain];
            BOOL handled = [sequence handleEvent:e replay:^(NSEvent *delayed) { [self mineSendEvent:delayed recognizeGestures:NO]; }];
            if (up && _gestureSequences[index] == sequence) {
                [_gestureSequences[index] release]; _gestureSequences[index] = nil;
                if (handled) _captured[index] = nil;
            }
            if (up && !index) mineResetPressureConfiguration();
            [sequence release];
            if (handled) return;
        }
    }
    NSUInteger button;
    switch (e.type) {
    case NSEventTypeKeyDown:
        if([self mineUsesContentTitlebar]&&e.keyCode==120&&(e.modifierFlags&NSEventModifierFlagControl)&&
           !(e.modifierFlags&(NSEventModifierFlagShift|NSEventModifierFlagOption|NSEventModifierFlagCommand)) &&
           NSApp.mainMenu.numberOfItems && _frame.size.width>0 && _frame.size.height>0) {
            // Control-F2 opens the application menu when the app owns its titlebar.
            CGFloat x=MAX(0,NSWidth(_frame)-66),y=MAX(0,NSHeight(_frame)-MAX(1,[self mineTitlebarHeight]));
            mineMenuBeginMainMenu(self,NSMakeRect(x,y,1,1),e);
            break;
        }
        if((e.modifierFlags&NSEventModifierFlagControl) && [self mineIsDefaultButtonKey:e]) { [self keyDown:e];break; }
        [self.firstResponder keyDown:e];
        break;
    case NSEventTypeKeyUp:
        [self.firstResponder keyUp:e];
        break;
    case NSEventTypeFlagsChanged:
        [self.firstResponder flagsChanged:e];
        break;
    case NSEventTypeLeftMouseDown:
    case NSEventTypeRightMouseDown:
    case NSEventTypeOtherMouseDown:
        if ([self isKindOfClass:NSPanel.class] && ((NSPanel *)self).becomesKeyOnlyIfNeeded &&
            [hit isKindOfClass:NSView.class]) {
            BOOL needsKey = (_style & NSWindowStyleMaskNonactivatingPanel)
                ? [(NSView *)hit needsPanelToBecomeKey] : hit.acceptsFirstResponder;
            if (needsKey) [self makeKeyWindow];
        }
        button = e.type == NSEventTypeLeftMouseDown    ? 0
                 : e.type == NSEventTypeRightMouseDown ? 1
                                                       : 2;
        if ([hit isKindOfClass:[NSView class]])
            _captured[button] = (NSView *)hit;
        if (button == 0) {
            BOOL canMove=[hit isKindOfClass:NSView.class];
            for(NSView *view=canMove ? (NSView *)hit : nil;canMove && view;view=view.superview)
                canMove=view.mouseDownCanMoveWindow;
            if(_movable && _movableByWindowBackground && canMove)
                [self performWindowDragWithEvent:e];
            if (hit.acceptsFirstResponder)
                [self makeFirstResponder:hit];
            [hit mouseDown:e];
        } else if (button == 1)
            [hit rightMouseDown:e];
        else
            [hit otherMouseDown:e];
        break;
    case NSEventTypeLeftMouseUp:
    case NSEventTypeRightMouseUp:
    case NSEventTypeOtherMouseUp:
        button = e.type == NSEventTypeLeftMouseUp ? 0 : e.type == NSEventTypeRightMouseUp ? 1 : 2;
        hit = _captured[button] ?: hit;
        _captured[button] = nil;
        if (button == 0)
            [hit mouseUp:e];
        else if (button == 1)
            [hit rightMouseUp:e];
        else
            [hit otherMouseUp:e];
        break;
    case NSEventTypeLeftMouseDragged:
        [(_captured[0] ?: hit) mouseDragged:e];
        break;
    case NSEventTypeRightMouseDragged:
        [(_captured[1] ?: hit) rightMouseDragged:e];
        break;
    case NSEventTypeOtherMouseDragged:
        [(_captured[2] ?: hit) otherMouseDragged:e];
        break;
    case NSEventTypeMouseMoved:
        if(_acceptsMouseMovedEvents&&!trackingHandled)[hit mouseMoved:e];
        break;
    case NSEventTypeMouseEntered:
        if(!trackingHandled)[hit mouseEntered:e];
        break;
    case NSEventTypeMouseExited:
        if(!trackingHandled)[hit mouseExited:e];
        break;
    case NSEventTypeScrollWheel:
        [hit scrollWheel:e];
        break;
    case NSEventTypeCursorUpdate:
        if(!trackingHandled)[hit cursorUpdate:e];
        break;
    }
}
- (BOOL)performKeyEquivalent:(NSEvent *)event {
    if([_content performKeyEquivalent:event])return YES;
    return [self minePerformDefaultButtonForEvent:event requireActive:NO];
}
- (void)mineReceiveHostEvent:(const struct mine_window_event *)input {
    NSPoint p = NSMakePoint(input->x, NSHeight(_frame) - input->y);
    // Sample the real Wayland input before queuing NSEvents. Wayland does not
    // expose motion over other applications, so keep the last observed point.
    if ((input->kind >= MINE_WIN_ENTER && input->kind <= MINE_WIN_SCROLL) ||
        input->kind == MINE_WIN_CURSOR_POSITION) {
        @synchronized(NSWindow.class) {
            lastPointerOnScreen = [self convertRectToScreen:(NSRect){p, NSZeroSize}].origin;
            havePointerLocation = YES;
        }
    }
    if (input->kind == MINE_WIN_BUTTON && input->pressed) {
        lastPointerPressWindow = _number;
        lastPointerPressTime = input->time;
    }
    if (input->kind == MINE_WIN_CURSOR_POSITION)
        return;
    NSEvent *event = nil;
    static const NSEventType downs[] = {NSEventTypeLeftMouseDown, NSEventTypeRightMouseDown,
                                        NSEventTypeOtherMouseDown};
    static const NSEventType ups[] = {NSEventTypeLeftMouseUp, NSEventTypeRightMouseUp,
                                      NSEventTypeOtherMouseUp};
    static const NSEventType drags[] = {NSEventTypeLeftMouseDragged, NSEventTypeRightMouseDragged,
                                        NSEventTypeOtherMouseDragged};
    switch (input->kind) {
    case MINE_WIN_BACKING_CHANGED:
        if (_visible) [self mineRefreshBackingScale];
        return;
    case MINE_WIN_REDRAW:
        // The host lost the window's pixels (X11 has no backing store) and the
        // retained frame is empty on the GPU path, so draw the whole window again.
        if (_visible) {
            self.viewsNeedDisplay = YES;
            [self displayIfNeeded];
        }
        return;
    case MINE_WIN_RESIZE: {
        if (input->flags & MINE_WINDOW_FLAG_POPUP && _hostTransientParent) {
            NSRect parent = _hostTransientParent.frame;
            [self setFrame:NSMakeRect(NSMinX(parent)+input->x, NSMaxY(parent)-input->y-input->height,
                                      input->width,input->height) display:YES];
            return;
        }
        BOOL previous=(_style & NSWindowStyleMaskFullScreen)!=0,fullscreen=(input->flags & MINE_WINDOW_FLAG_FULLSCREEN)!=0;
        BOOL wasResizing = _inLiveResize;
        _inLiveResize=(input->flags & MINE_WINDOW_FLAG_RESIZING)!=0;
        if (_inLiveResize && !wasResizing) [_content mineLiveResizeChanged:YES];
        if(fullscreen)_style|=NSWindowStyleMaskFullScreen;else _style&=~NSWindowStyleMaskFullScreen;
        if(_hasFullscreenRequest && fullscreen==_requestedFullscreen)_hasFullscreenRequest=NO;
        NSSize size=NSMakeSize(input->width,input->height);
        // A toplevel's first configure can predate the fixed size limits sent
        // when it was mapped. Keep the application-supplied frame for panels
        // and alerts, unless entering or leaving fullscreen.
        if (!fullscreen && !previous && !(_style & NSWindowStyleMaskResizable))
            size = _frame.size;
        if (_inLiveResize &&
            (_resizeIncrements.width>1 || _resizeIncrements.height>1)) {
            NSSize minimum=self.minSize, maximum=self.maxSize;
            if (_resizeIncrements.width>1)
                size.width=MAX(1,MIN(MAX(maximum.width,minimum.width),minimum.width+
                    MAX(0,round((size.width-minimum.width)/_resizeIncrements.width))*_resizeIncrements.width));
            if (_resizeIncrements.height>1)
                size.height=MAX(1,MIN(MAX(maximum.height,minimum.height),minimum.height+
                    MAX(0,round((size.height-minimum.height)/_resizeIncrements.height))*_resizeIncrements.height));
        }
        [self setFrame:(NSRect){_frame.origin,size} display:NO];
        if(previous!=fullscreen) {
            [_content setFrame:[self mineContentViewRect]];
            [self mineUpdateToolbarFrame];
            [self mineLayoutWindowChrome];self.viewsNeedDisplay=YES;
        }
        [self displayIfNeeded];
        if (!_inLiveResize && wasResizing) [_content mineLiveResizeChanged:NO];
        if(previous!=fullscreen)
            [NSNotificationCenter.defaultCenter postNotificationName:fullscreen ? NSWindowDidEnterFullScreenNotification : NSWindowDidExitFullScreenNotification object:self];
        return;
    }
    case MINE_WIN_CLOSE:
        [self performClose:nil];
        return;
    case MINE_WIN_FOCUS:
        if (input->pressed) {
            if (![self isKindOfClass:NSPanel.class] || !((NSPanel *)self).becomesKeyOnlyIfNeeded)
                [self makeKeyWindow];
            [self makeMainWindow];
        } else if (self.keyWindow)
            [NSApp mineSetKey:nil];
        return;
    case MINE_WIN_KEY:
    case MINE_WIN_MODIFIERS:
        if (input->kind == MINE_WIN_KEY && input->pressed && getenv("MINE_TRACE_KEY"))
            fprintf(stderr, "mine: key code=%d chars=%s uptime=%.6f\n", input->code,
                    input->characters, monotonicSeconds());
        event =
            [NSEvent keyEventWithType:input->kind == MINE_WIN_MODIFIERS ? NSEventTypeFlagsChanged
                                      : input->pressed                  ? NSEventTypeKeyDown
                                                                        : NSEventTypeKeyUp
                                   location:p
                              modifierFlags:input->modifiers
                                  timestamp:input->time
                               windowNumber:_number
                                    context:nil
                                 characters:[NSString stringWithUTF8String:input->characters]
                charactersIgnoringModifiers:[NSString stringWithUTF8String:input->plain]
                                  isARepeat:NO
                                    keyCode:input->code];
        break;
    case MINE_WIN_ENTER:
    case MINE_WIN_LEAVE:
        event =
            [NSEvent enterExitEventWithType:input->kind == MINE_WIN_ENTER ? NSEventTypeMouseEntered
                                                                          : NSEventTypeMouseExited
                                   location:p
                              modifierFlags:input->modifiers
                                  timestamp:input->time
                               windowNumber:_number
                                    context:nil
                                eventNumber:++_eventNumber
                             trackingNumber:0
                                   userData:NULL];
        break;
    case MINE_WIN_SCROLL:
        event = [NSEvent mineScrollAt:p
                                flags:input->modifiers
                                 time:input->time
                               window:_number
                               deltaX:input->dx
                               deltaY:input->dy
                          scrollFlags:input->flags];
        break;
    case MINE_WIN_BUTTON:
    case MINE_WIN_MOTION: {
        unsigned button = input->kind == MINE_WIN_BUTTON
                              ? input->code
                              : (_pressed ? (unsigned)__builtin_ctzl(_pressed) : 0);
        unsigned slot = button < 2 ? button : 2;
        NSEventType type;
        if (input->kind == MINE_WIN_MOTION)
            type = _pressed ? drags[slot] : NSEventTypeMouseMoved;
        else {
            type = input->pressed ? downs[slot] : ups[slot];
            mineAppKitSetPressedMouseButton(button,input->pressed!=0);
            if (button < 8 * sizeof(_pressed)) {
                if (input->pressed)
                    _pressed |= 1UL << button;
                else
                    _pressed &= ~(1UL << button);
            }
            if (input->pressed) {
                BOOL consecutive = input->time - _lastClickTime[slot] <= .5 &&
                                   fabs(p.x - _lastClickPoint[slot].x) < 4 &&
                                   fabs(p.y - _lastClickPoint[slot].y) < 4;
                _clicks[slot] = consecutive ? _clicks[slot] + 1 : 1;
                _lastClickTime[slot] = input->time;
                _lastClickPoint[slot] = p;
            }
        }
        event = [NSEvent mouseEventWithType:type
                                   location:p
                              modifierFlags:input->modifiers
                                  timestamp:input->time
                               windowNumber:_number
                                    context:nil
                                eventNumber:++_eventNumber
                                 clickCount:_clicks[slot]
                                   pressure:_pressed ? 1 : 0];
        [event mineSetButton:button deltaX:input->dx deltaY:input->dy];
        [event mineSetClickStage:(input->pressed ? 1 : 0)
                       transition:(input->pressed ? 1 : 2)];
        break;
    }
    }
    if (event) {
        [event mineMarkHostInputWithSerial:input->serial];
        [NSApp postEvent:event atStart:NO];
    }
}
- (BOOL)validateMenuItem:(NSMenuItem *)item {
    SEL action=item.action;
    // Undo/redo require a real undo manager; Mine does not yet implement one.
    if(action==@selector(undo:) || action==@selector(redo:))return NO;
    return YES;
}
- (void)performWindowDragWithEvent:(NSEvent *)event {
    if(event.windowNumber!=_number || (event.type!=NSEventTypeLeftMouseDown && event.type!=NSEventTypeLeftMouseDragged))
        mineRaise(NSInvalidArgumentException,@"Window drag requires a left mouse event for this window");
    if(_movable && !mine_window_begin_move(_number,event.mineWaylandSerial)) {
        [NSNotificationCenter.defaultCenter postNotificationName:NSWindowWillMoveNotification object:self];
        mineAppKitSetPressedMouseButton(0,NO);
        _pressed=0;_captured[0]=nil;
    }
}
- (void)dealloc {
    for(NSWindow *child in _childWindows)if(child.parentWindow==self)child.parentWindow=nil;
    [_childWindows release];
    [_toolTipTimer invalidate]; [_toolTipTimer release]; [_visibleToolTip release];
    [_animations release];
    for (NSUInteger i=0;i<3;++i) [_gestureSequences[i] release];
    [NSApp removeWindowsItem:self];
    [NSApp mineUnregisterWindowNumber:_number];
    @synchronized(NSWindow.class) {
        if(_frameAutosaveName.length && [frameNames[_frameAutosaveName] integerValue]==_number)
            [frameNames removeObjectForKey:_frameAutosaveName];
    }
    [_frameAutosaveName release];
    if(_visible)[self mineCloseHostWindow];
    else if(_gpuUI)mine_ui_gpu_destroy(_gpuUI);
    [_content mineSetRootWindow:nil];
    [_toolbarView mineSetRootWindow:nil];
    [_titlebarView mineSetRootWindow:nil];[_titlebarView release];
    [_titlebarAccessoryRoot mineSetRootWindow:nil];
    for(NSTitlebarAccessoryViewController *controller in _titlebarAccessories)[controller mineSetAccessoryWindow:nil];
    [_titlebarAccessories release];[_titlebarAccessorySideRoot release];[_titlebarAccessoryRoot release];
    [_toolbar mineSetWindow:nil]; [_toolbar release];
    [_content release];
    [_contentController release];
    [_defaultButtonCell release];
    [_secureEditor release];
    [_fieldEditor release];
    [_title release];
    [_background release];
    [_colorSpace release];
    [_representedURL release];
    [super dealloc];
}
@synthesize restorationClass = _restorationClass;
@end
