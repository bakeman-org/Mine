/* SPDX-License-Identifier: MIT */
#import "WebKitDrawing.h"
#import <Foundation/NSURL.h>
#import <WebKit/WebKit.h>
#import <AppKit/NSGraphics.h>
#import <AppKit/NSImage.h>
#include <math.h>
#include <mine/web_abi.h>

@interface NSImage (MineWebSnapshot)
+ (instancetype)mineImageWithPremultipliedPixels:(const uint32_t *)pixels width:(NSUInteger)width height:(NSUInteger)height;
@end

@interface WebPreferences (MineRendering)
- (uint32_t)mineOptions;
@end
@implementation WebPreferences
+ (WebPreferences *)standardPreferences {
    static WebPreferences *preferences;
    @synchronized(self) { if (!preferences) preferences=[[self alloc]init]; }
    return preferences;
}
- (instancetype)init { return [self initWithIdentifier:nil]; }
- (instancetype)initWithIdentifier:(NSString *)identifier {
    if ((self=[super init])) {
        _identifier=[identifier copy];
        _javaScriptEnabled=_loadsImagesAutomatically=_allowsAnimatedImages=_allowsAnimatedImageLooping=YES;
    }
    return self;
}
- (uint32_t)mineOptions {
    return (self.javaScriptEnabled?0:MINE_WEB_DISABLE_JAVASCRIPT) |
           (self.loadsImagesAutomatically?0:MINE_WEB_DISABLE_IMAGES) |
           (self.javaScriptCanOpenWindowsAutomatically?0:MINE_WEB_DISABLE_SCRIPT_WINDOWS);
}
- (void)dealloc { [_identifier release]; [super dealloc]; }
@end

@interface WebFrame (MineContent)
- (instancetype)initWithView:(WebView *)view;
- (void)detach;
- (void)mineLoadInteractiveContent;
- (NSData *)pixelsWide:(int)width high:(int)height;
- (void)drawInContext:(NSGraphicsContext *)context bounds:(NSRect)bounds dirty:(NSRect)dirty
               pixels:(const uint32_t *)pixels width:(NSUInteger)width height:(NSUInteger)height;
@end

@interface WebView (MineInteractiveContent)
- (void)mineLoadHTMLString:(NSString *)string baseURL:(NSURL *)url;
@end

@implementation WebFrame {
    WebView *_view;
    NSData *_document, *_pixels;
    NSImage *_gpuImage;
    NSString *_base;
    int _width, _height;
    uint32_t _options;
}
- (instancetype)initWithView:(WebView *)view {
    if ((self = [super init]))
        _view = view;
    return self;
}
- (void)detach {
    _view = nil;
}
- (void)mineLoadInteractiveContent {
    if (_document)
        [_view mineLoadHTMLString:[[[NSString alloc] initWithData:_document encoding:NSUTF8StringEncoding] autorelease]
                         baseURL:_base ? [NSURL URLWithString:_base] : nil];
}
- (void)loadHTMLString:(NSString *)string baseURL:(NSURL *)url {
    NSData *document = [[string dataUsingEncoding:NSUTF8StringEncoding] retain];
    NSString *base = [url.absoluteString copy];
    [_document release];
    _document = document;
    [_base release];
    _base = base;
    [_pixels release];
    _pixels = nil;
    [_gpuImage release];
    _gpuImage = nil;
    [_view mineLoadHTMLString:string baseURL:url];
    _view.needsDisplay = YES;
}
- (NSData *)pixelsWide:(int)width high:(int)height {
    if (!_document)
        return nil;
    uint32_t options=[_view.preferences mineOptions];
    if (!_pixels || width != _width || height != _height || options!=_options) {
        NSMutableData *next = [NSMutableData dataWithLength:(NSUInteger)width * height * 4];
        if (mine_web_render_configured(_document.bytes, _document.length, _base.UTF8String, width, height,
                                       next.mutableBytes, options))
            return nil;
        [_pixels release];
        _pixels = [next retain];
        [_gpuImage release];
        _gpuImage = nil;
        _options=options;
        _width = width;
        _height = height;
    }
    return _pixels;
}
- (void)drawInContext:(NSGraphicsContext *)context bounds:(NSRect)bounds dirty:(NSRect)dirty
               pixels:(const uint32_t *)pixels width:(NSUInteger)width height:(NSUInteger)height {
    mineWebDrawPixels(context,bounds,dirty,pixels,width,height,&_gpuImage);
}
- (void)dealloc {
    [_document release];
    [_base release];
    [_pixels release];
    [_gpuImage release];
    [super dealloc];
}
@end

@implementation WebView {
    WebFrame *_mainFrame;
    WKWebView *_interactiveView;
    WebPreferences *_preferences;
}
- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _mainFrame = [[WebFrame alloc] initWithView:self];
        _preferences = [[WebPreferences standardPreferences] retain];
    }
    return self;
}
- (instancetype)initWithFrame:(NSRect)frame frameName:(NSString *)name groupName:(NSString *)group {
    return [self initWithFrame:frame];
}
- (WebFrame *)mainFrame {
    return _mainFrame;
}
- (WebPreferences *)preferences { return _preferences; }
- (void)setPreferences:(WebPreferences *)preferences {
    if (_preferences == preferences) return;
    WebPreferences *next = [(preferences ?: [WebPreferences standardPreferences]) retain];
    [_preferences release]; _preferences = next;
    [_interactiveView mineSetLegacyOptions:[_preferences mineOptions]];
}
- (WKWebView *)mineInteractiveView {
    if (!_interactiveView) {
        _interactiveView = [[WKWebView alloc] initWithFrame:self.bounds];
        _interactiveView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        [_interactiveView mineSetLegacyOptions:[_preferences mineOptions]];
        [self addSubview:_interactiveView];
        [_mainFrame mineLoadInteractiveContent];
    }
    return _interactiveView;
}
- (void)mineLoadHTMLString:(NSString *)string baseURL:(NSURL *)url {
    // Offscreen WebFrames retain their immediate snapshot path without
    // starting a second browser process. A window or actual input creates
    // the persistent child and loads the current document once.
    if (!_interactiveView) {
        if (self.window) [self mineInteractiveView];
        return;
    }
    WKWebView *view = _interactiveView;
    [view mineSetLegacyOptions:[_preferences mineOptions]];
    [view mineResetLegacySnapshot];
    [view loadHTMLString:string baseURL:url];
}
- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    if (self.window && !_interactiveView) [self mineInteractiveView];
}
- (void)setFrame:(NSRect)frame {
    [super setFrame:frame];
    _interactiveView.frame = self.bounds;
}
- (void)setBounds:(NSRect)bounds {
    [super setBounds:bounds];
    _interactiveView.frame = self.bounds;
}
#define FORWARD_WEB_EVENT(method) \
- (void)method:(NSEvent *)event { [[self mineInteractiveView] method:event]; }
FORWARD_WEB_EVENT(mouseDown)
FORWARD_WEB_EVENT(mouseUp)
FORWARD_WEB_EVENT(mouseDragged)
FORWARD_WEB_EVENT(rightMouseDown)
FORWARD_WEB_EVENT(rightMouseUp)
FORWARD_WEB_EVENT(rightMouseDragged)
FORWARD_WEB_EVENT(otherMouseDown)
FORWARD_WEB_EVENT(otherMouseUp)
FORWARD_WEB_EVENT(otherMouseDragged)
FORWARD_WEB_EVENT(mouseMoved)
FORWARD_WEB_EVENT(mouseEntered)
FORWARD_WEB_EVENT(mouseExited)
FORWARD_WEB_EVENT(keyDown)
FORWARD_WEB_EVENT(keyUp)
FORWARD_WEB_EVENT(flagsChanged)
FORWARD_WEB_EVENT(scrollWheel)
#undef FORWARD_WEB_EVENT
- (void)insertText:(id)text { [[self mineInteractiveView] insertText:text]; }
- (void)copy:(id)sender { [[self mineInteractiveView] copy:sender]; }
- (void)cut:(id)sender { [[self mineInteractiveView] cut:sender]; }
- (void)paste:(id)sender { [[self mineInteractiveView] paste:sender]; }
- (void)selectAll:(id)sender { [[self mineInteractiveView] selectAll:sender]; }
- (void)undo:(id)sender { [[self mineInteractiveView] undo:sender]; }
- (void)redo:(id)sender { [[self mineInteractiveView] redo:sender]; }
- (BOOL)isFlipped {
    return YES;
}
- (void)drawRect:(NSRect)dirty {
    NSRect bounds = self.bounds;
    double w = ceil(bounds.size.width), h = ceil(bounds.size.height);
    if (!(w > 0 && h > 0 && w <= MINE_WEB_MAX_SIDE && h <= MINE_WEB_MAX_SIDE &&
          w * h <= MINE_WEB_MAX_PIXELS))
        return;
    NSGraphicsContext *context = NSGraphicsContext.currentContext;
    if (!context)
        return;
    // Window-backed legacy WebViews use the same persistent, asynchronous
    // browser child as WKWebView. Its native hit-testing receives real input.
    // Keep the legacy immediate offscreen drawing contract for callers which
    // draw a newly loaded WebFrame directly without running a window loop.
    if (self.window && _interactiveView) return;
    if ([_interactiveView mineDrawSnapshotInContext:context bounds:bounds dirty:dirty]) return;
    const uint32_t *pixels = [_mainFrame pixelsWide:(int)w high:(int)h].bytes;
    [_mainFrame drawInContext:context bounds:bounds dirty:dirty pixels:pixels width:(NSUInteger)w height:(NSUInteger)h];
}
- (void)dealloc {
    [_mainFrame detach];
    [_mainFrame release];
    [_interactiveView release];
    [_preferences release];
    [super dealloc];
}
@end

void mineWebDrawPixels(NSGraphicsContext *context, NSRect bounds, NSRect dirty,
                       const uint32_t *pixels, NSUInteger w, NSUInteger h,
                       NSImage **cachedImage) {
    MineCanvas canvas=context.mineCanvas;
    NSAffineTransformStruct t = canvas.transform;
    double det = t.m11 * t.m22 - t.m12 * t.m21;
    if ((!canvas.pixels && !canvas.gpu) || !pixels || !w || !h ||
        bounds.size.width <= 0 || bounds.size.height <= 0 || det == 0 || !isfinite(det))
        return;
    NSRect local = NSIntersectionRect(bounds, dirty);
    if (NSIsEmptyRect(local)) return;
    if (canvas.gpu) {
        // Keep one immutable image per browser snapshot. NSImage owns its
        // resident textures per renderer, so expose/clip paints do not upload
        // the same snapshot again. Snapshot replacement releases this cache.
        if (!*cachedImage)
            *cachedImage=[[NSImage mineImageWithPremultipliedPixels:pixels width:w height:h] retain];
        [context saveGraphicsState];
        @try {
            NSRectClip(local);
            // Browser rows start at the view's minimum y, unlike NSImage's
            // bottom-up source coordinates. This mapping does not depend on
            // whether the caller installed a flipped view in the context.
            [context mineSetTransform:(NSAffineTransformStruct){1,0,0,-1,0,NSMinY(bounds)+NSMaxY(bounds)} append:YES];
            [*cachedImage drawInRect:bounds fromRect:NSZeroRect operation:NSCompositeCopy fraction:1
                respectFlipped:NO hints:@{NSImageHintInterpolation:@(NSImageInterpolationNone)}];
        } @finally { [context restoreGraphicsState]; }
        return;
    }
    NSRect clip = NSIntersectionRect(canvas.clip, canvas.baseClip);
    for (NSInteger y = (NSInteger)floor(NSMinY(clip)); y < ceil(NSMaxY(clip)); ++y) {
        for (NSInteger x = (NSInteger)floor(NSMinX(clip)); x < ceil(NSMaxX(clip)); ++x) {
            double dx = x + 0.5 - t.tX, dy = y + 0.5 - t.tY;
            NSPoint point =
                NSMakePoint((dx * t.m22 - dy * t.m21) / det, (dy * t.m11 - dx * t.m12) / det);
            if (!NSPointInRect(point, local))
                continue;
            NSUInteger sx = (NSUInteger)((point.x - bounds.origin.x) * w / bounds.size.width);
            NSUInteger sy = (NSUInteger)((point.y - bounds.origin.y) * h / bounds.size.height);
            if (sx >= (NSUInteger)w || sy >= (NSUInteger)h)
                continue;
            uint32_t src = pixels[sy * (NSUInteger)w + sx];
            NSUInteger i = (canvas.height - 1 - y) * canvas.width + x;
            unsigned a = canvas.mask ? canvas.mask[i] : 255;
            if (a == 255)
                canvas.pixels[i] = src;
            else if (a) {
                uint32_t dst = canvas.pixels[i], mixed = 0;
                for (unsigned bit = 0; bit < 32; bit += 8)
                    mixed |=
                        ((((src >> bit & 255) * a + (dst >> bit & 255) * (255 - a) + 127) / 255)
                         << bit);
                canvas.pixels[i] = mixed;
            }
        }
    }
}
