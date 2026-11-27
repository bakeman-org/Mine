/* SPDX-License-Identifier: MIT */
#import "CAAnimationPrivate.h"
#include <dispatch/dispatch.h>
#include <mach/mach_time.h>
#include <mine/opengl_abi.h>
#include <stdatomic.h>
#include <math.h>

@interface MineOpenGLLayerTimer : NSObject {
@public
    __weak CAOpenGLLayer *layer;
}
- (void)tick:(NSTimer *)timer;
@end

@implementation MineOpenGLLayerTimer
- (void)tick:(NSTimer *)timer {
    CAOpenGLLayer *current = layer;
    if (!current) { [timer invalidate]; return; }
    if (!current.hidden && !NSIsEmptyRect(current.visibleRect)) [current display];
}
@end

@implementation CAOpenGLLayer {
    NSLock *_contextLock;
    CGLPixelFormatObj _pixelFormat;
    _Atomic(CGLContextObj) _context;
    CGColorSpaceRef _colorspace;
    NSTimer *_displayTimer;
    int32_t _pixelWidth, _pixelHeight;
    uint64_t _bitmapSerial, _queuedBitmapSerial;
    BOOL _asynchronous, _hosted, _externalDrawable, _drawableReady, _drawing, _updatingContents;
}

- (instancetype)init {
    if ((self = [super init])) _contextLock = [NSLock new];
    return self;
}

- (instancetype)initWithLayer:(id)layer {
    if ((self = [super initWithLayer:layer]) && [layer isKindOfClass:CAOpenGLLayer.class]) {
        _colorspace = CGColorSpaceRetain([(CAOpenGLLayer *)layer colorspace]);
        _asynchronous = [(CAOpenGLLayer *)layer isAsynchronous];
        _wantsExtendedDynamicRangeContent = [(CAOpenGLLayer *)layer wantsExtendedDynamicRangeContent];
    }
    return self;
}

- (CGLPixelFormatObj)copyCGLPixelFormatForDisplayMask:(uint32_t)mask {
    (void)mask;
    CGLPixelFormatAttribute attributes[] = {kCGLPFADoubleBuffer, kCGLPFAWindow, 0};
    CGLPixelFormatObj format = NULL;
    GLint count = 0;
    CGLChoosePixelFormat(attributes, &format, &count);
    return format;
}
- (void)releaseCGLPixelFormat:(CGLPixelFormatObj)format { CGLReleasePixelFormat(format); }
- (CGLContextObj)copyCGLContextForPixelFormat:(CGLPixelFormatObj)format {
    CGLContextObj context = NULL;
    CGLCreateContext(format, NULL, &context);
    return context;
}
- (void)releaseCGLContext:(CGLContextObj)context { CGLReleaseContext(context); }

- (BOOL)canDrawInCGLContext:(CGLContextObj)context pixelFormat:(CGLPixelFormatObj)format
              forLayerTime:(CFTimeInterval)time displayTime:(const CVTimeStamp *)timestamp {
    return YES;
}
- (void)drawInCGLContext:(CGLContextObj)context pixelFormat:(CGLPixelFormatObj)format
           forLayerTime:(CFTimeInterval)time displayTime:(const CVTimeStamp *)timestamp {
    CGLFlushDrawable(context);
}

- (CGColorSpaceRef)colorspace {
    return _colorspace;
}
- (void)setColorspace:(CGColorSpaceRef)space {
    if (_colorspace == space) return;
    CGColorSpaceRetain(space);
    CGColorSpaceRelease(_colorspace);
    _colorspace = space;
    [self setNeedsDisplay];
}
- (BOOL)isAsynchronous { return _asynchronous; }
- (void)mineUpdateTimer {
    if (_asynchronous && (!_hosted || _drawableReady)) {
        if (_displayTimer) return;
        MineOpenGLLayerTimer *target = [MineOpenGLLayerTimer new];
        target->layer = self;
        _displayTimer = [[NSTimer timerWithTimeInterval:1.0 / 60 target:target
            selector:@selector(tick:) userInfo:nil repeats:YES] retain];
        [target release];
        [NSRunLoop.mainRunLoop addTimer:_displayTimer forMode:NSRunLoopCommonModes];
    } else if (_displayTimer) {
        [_displayTimer invalidate];
        [_displayTimer release];
        _displayTimer = nil;
    }
}
- (void)setAsynchronous:(BOOL)value {
    _asynchronous = value;
    [self mineUpdateTimer];
    [self setNeedsDisplay];
}

- (BOOL)mineMakeContext {
    if (atomic_load_explicit(&_context, memory_order_acquire)) return YES;
    [_contextLock lock];
    @try {
        if (_context) return YES;
        _pixelFormat = [self copyCGLPixelFormatForDisplayMask:0];
        if (!_pixelFormat) return NO;
        CGLContextObj context = [self copyCGLContextForPixelFormat:_pixelFormat];
        if (context) {
            mine_cgl_use_layer_context(context);
            atomic_store_explicit(&_context, context, memory_order_release);
            return YES;
        }
        [self releaseCGLPixelFormat:_pixelFormat];
        _pixelFormat = NULL;
        return NO;
    } @finally { [_contextLock unlock]; }
}

- (void)setNeedsDisplay {
    if (!_updatingContents) [super setNeedsDisplay];
}
- (BOOL)mineHasDirectOpenGLDrawable { return _externalDrawable; }

// AppKit supplies a clipped, integer-scale window rectangle for a layer that
// can live in its own Wayland subsurface. Other layers use the same GL context
// with a bitmap drawable that the normal layer tree composites.
- (BOOL)mineAttachOpenGLToWindow:(int64_t)window x:(int32_t)x y:(int32_t)y
                          width:(int32_t)width height:(int32_t)height scale:(int32_t)scale {
    if (width <= 0 || height <= 0 || scale < 1 || width > 16384 / scale || height > 16384 / scale) {
        if (_context) {
            if (CGLLockContext(_context)) return _externalDrawable;
            _hosted = YES;
            if (_drawableReady) mine_cgl_drawable(_context, 0, 0, 0);
            _drawableReady = NO;
            _externalDrawable = NO;
            CGLUnlockContext(_context);
        }
        [self mineUpdateTimer];
        return NO;
    }
    if (![self mineMakeContext]) return NO;
    if (CGLLockContext(_context)) return _externalDrawable;
    _hosted = YES;
    int result = mine_cgl_window(_context, window, x, y, width, height, scale, window != 0);
    BOOL changed = NO;
    if (result >= 0) {
        changed = !_drawableReady || _externalDrawable != (result == 1) ||
            _pixelWidth != width * scale || _pixelHeight != height * scale;
        _pixelWidth = width * scale;
        _pixelHeight = height * scale;
        _externalDrawable = result == 1;
        _drawableReady = YES;
    }
    CGLUnlockContext(_context);
    if (changed) [self setNeedsDisplay];
    [self mineUpdateTimer];
    return _externalDrawable;
}

- (void)minePublishBitmap:(CGImageRef)image serial:(uint64_t)serial {
    if ((_hosted && !_drawableReady) || _externalDrawable || serial <= _bitmapSerial) return;
    _bitmapSerial = serial;
    _updatingContents = YES;
    @try { self.contents = (id)image; }
    @finally { _updatingContents = NO; }
}

- (void)mineCaptureBitmap {
    int32_t width, height;
    uint64_t serial;
    if (mine_cgl_copy_frame(_context, NULL, 0, &width, &height, &serial) != 1 ||
        _queuedBitmapSerial == serial) return;
    NSMutableData *data = [NSMutableData dataWithLength:(NSUInteger)width * height * 4];
    if (mine_cgl_copy_frame(_context, data.mutableBytes, data.length / 4, &width, &height, &serial) != 1)
        return;
    CGDataProviderRef provider = CGDataProviderCreateWithCFData((CFDataRef)data);
    CGColorSpaceRef space = _colorspace ? CGColorSpaceRetain(_colorspace) : CGColorSpaceCreateDeviceRGB();
    CGImageRef image = CGImageCreate(width, height, 8, 32, (size_t)width * 4, space,
        kCGBitmapByteOrder32Little | kCGImageAlphaPremultipliedFirst,
        provider, NULL, true, kCGRenderingIntentDefault);
    if (image) {
        _queuedBitmapSerial = serial;
        if (NSThread.isMainThread) {
            [self minePublishBitmap:image serial:serial];
            CGImageRelease(image);
        } else {
            dispatch_async(dispatch_get_main_queue(), ^{
                [self minePublishBitmap:image serial:serial];
                CGImageRelease(image);
            });
        }
    }
    CGColorSpaceRelease(space);
    CGDataProviderRelease(provider);
}

- (void)display {
    if (![self mineMakeContext]) return;
    if (CGLLockContext(_context)) return;
    if (_drawing) {
        CGLUnlockContext(_context);
        return;
    }
    CGLContextObj previous = CGLRetainContext(CGLGetCurrentContext());
    @try {
        if (self.hidden || (_hosted && !_drawableReady)) return;
        if (!_hosted) {
            if (NSIsEmptyRect(self.visibleRect)) return;
            CGSize size = self.bounds.size;
            double width = ceil(size.width * self.contentsScale), height = ceil(size.height * self.contentsScale);
            if (!(width > 0 && height > 0 && width <= 16384 && height <= 16384)) return;
            if (!_drawableReady || width != _pixelWidth || height != _pixelHeight) {
                if (mine_cgl_drawable(_context, width, height, 1)) return;
                _pixelWidth = width;
                _pixelHeight = height;
                _drawableReady = YES;
            }
        }
        if (CGLSetCurrentContext(_context)) return;
        _drawing = YES;
        uint64_t swaps, reads, finalSwaps, finalReads;
        mine_cgl_present_stats(_context, &swaps, &reads);
        CFTimeInterval time = [self convertTime:CACurrentMediaTime() fromLayer:nil];
        CVTimeStamp timestamp = {.hostTime = mach_absolute_time(), .flags = kCVTimeStampHostTimeValid};
        glViewport(0, 0, _pixelWidth, _pixelHeight);
        if (![self canDrawInCGLContext:_context pixelFormat:_pixelFormat forLayerTime:time displayTime:&timestamp])
            return;
        [self drawInCGLContext:_context pixelFormat:_pixelFormat forLayerTime:time displayTime:&timestamp];
        // Draw callbacks can present themselves. Commit exactly once even
        // when a subclass performs its own CGLFlushDrawable.
        mine_cgl_present_stats(_context, &finalSwaps, &finalReads);
        if (swaps == finalSwaps && reads == finalReads) CGLFlushDrawable(_context);
        if (!mine_cgl_direct(_context)) [self mineCaptureBitmap];
    } @finally {
        _drawing = NO;
        if (previous != _context) CGLSetCurrentContext(previous);
        CGLUnlockContext(_context);
        CGLReleaseContext(previous);
    }
}

- (void)dealloc {
    [_displayTimer invalidate];
    [_displayTimer release];
    if (_context) {
        if (_drawableReady) mine_cgl_drawable(_context, 0, 0, 0);
        [self releaseCGLContext:_context];
    }
    if (_pixelFormat) [self releaseCGLPixelFormat:_pixelFormat];
    CGColorSpaceRelease(_colorspace);
    [_contextLock release];
    [super dealloc];
}
@end
