/* SPDX-License-Identifier: MIT */
#import <AppKit/AppKit.h>
#import <ScreenCaptureKit/ScreenCaptureKit.h>
#include <mach/mach_time.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

#define CHECK(x) do { if (!(x)) { fprintf(stderr, "ScreenCaptureKit:%d: %s\n", __LINE__, #x); exit(1); } } while (0)

@interface ColorView : NSView {
    NSColor *_color;
}
- (void)fillWithColor:(NSColor *)color;
@end
@implementation ColorView
- (void)fillWithColor:(NSColor *)color {
    [_color release];
    _color = [color retain];
    [self setNeedsDisplay:YES];
}
- (void)drawRect:(NSRect)rect {
    [_color setFill];
    NSRectFill(self.bounds);
}
- (void)dealloc { [_color release]; [super dealloc]; }
@end

@interface CaptureCheck : NSObject <SCStreamDelegate, SCStreamOutput> {
@public unsigned colors, frames;
    int stopError;
    int64_t lastPTS;
}
@end
@implementation CaptureCheck
- (void)stream:(SCStream *)stream didOutputSampleBuffer:(CMSampleBufferRef)sample ofType:(SCStreamOutputType)type {
    CHECK(type == SCStreamOutputTypeScreen && CMSampleBufferDataIsReady(sample));
    CVPixelBufferRef image = CMSampleBufferGetImageBuffer(sample);
    CHECK(image && CVPixelBufferGetWidth(image) == 48 && CVPixelBufferGetHeight(image) == 32);
    CHECK(CVPixelBufferGetPixelFormatType(image) == kCVPixelFormatType_32BGRA);
    CMTime pts = CMSampleBufferGetPresentationTimeStamp(sample);
    CHECK(pts.value > lastPTS && pts.timescale == 1000000000);
    lastPTS = pts.value;
    CHECK(!CVPixelBufferLockBaseAddress(image, kCVPixelBufferLock_ReadOnly));
    const uint8_t *pixel = (const uint8_t *)CVPixelBufferGetBaseAddress(image) +
        16 * CVPixelBufferGetBytesPerRow(image) + 24 * 4;
    CHECK(pixel[0] < 3 && pixel[3] > 252);
    unsigned color = pixel[2] > 252 && pixel[1] < 3 ? 1u : (pixel[1] > 252 && pixel[2] < 3 ? 2u : 0u);
    CHECK(color);
    CHECK(!CVPixelBufferUnlockBaseAddress(image, kCVPixelBufferLock_ReadOnly));
    __atomic_add_fetch(&frames, 1, __ATOMIC_RELAXED);
    __atomic_or_fetch(&colors, color, __ATOMIC_RELEASE);
}
- (void)stream:(SCStream *)stream didStopWithError:(NSError *)error {
    CHECK([error.domain isEqualToString:SCStreamErrorDomain]);
    __atomic_store_n(&stopError, (int)error.code, __ATOMIC_RELEASE);
}
@end

static void pump(double seconds) {
    @autoreleasepool {
        NSDate *until = [NSDate dateWithTimeIntervalSinceNow:seconds];
        NSEvent *event = [NSApp nextEventMatchingMask:NSEventMaskAny untilDate:until
                                             inMode:NSDefaultRunLoopMode dequeue:YES];
        if (event) [NSApp sendEvent:event];
        [NSApp updateWindows];
        [NSRunLoop.mainRunLoop runUntilDate:until];
    }
}
static void waitFor(BOOL (^finished)(void)) {
    uint64_t deadline = mach_absolute_time() + 6000000000;
    while (!finished() && mach_absolute_time() < deadline)
        pump(.01);
    CHECK(finished());
}

static NSWindow *newWindow(NSString *title, NSRect frame, NSColor *color, ColorView **content) {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:frame
        styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
    [window setReleasedWhenClosed:NO];
    window.title = title;
    ColorView *view = [[ColorView alloc] initWithFrame:NSMakeRect(0, 0, frame.size.width, frame.size.height)];
    [view fillWithColor:color];
    window.contentView = view;
    if (content) *content = view;
    [view release];
    [window orderFrontRegardless];
    return window;
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp finishLaunching];
        ColorView *targetView;
        NSWindow *target = newWindow(@"Selected application window", NSMakeRect(15, 30, 100, 68),
                                     NSColor.redColor, &targetView);
        NSWindow *other = newWindow(@"Unselected application window", NSMakeRect(160, 30, 110, 72),
                                    NSColor.blueColor, NULL);
        for (unsigned i = 0; i < 30; ++i) pump(.01);
        __block SCShareableContent *content = nil;
        __block int enumerated = 0;
        [SCShareableContent getShareableContentExcludingDesktopWindows:YES onScreenWindowsOnly:YES
            completionHandler:^(SCShareableContent *value, NSError *error) {
                CHECK(value && !error);
                content = [value retain];
                __atomic_store_n(&enumerated, 1, __ATOMIC_RELEASE);
        }];
        waitFor(^BOOL { return __atomic_load_n(&enumerated, __ATOMIC_ACQUIRE); });
        SCWindow *selected = nil, *unselected = nil;
        for (SCWindow *window in content.windows) {
            if (window.windowID == target.windowNumber) selected = window;
            if (window.windowID == other.windowNumber) unselected = window;
        }
        CHECK(selected && unselected && selected.onScreen && selected.owningApplication.processID == getpid());
        CHECK([selected.title isEqualToString:target.title] && selected.frame.size.width == 100);
        SCContentFilter *windowFilter = [[[SCContentFilter alloc] initWithDesktopIndependentWindow:selected] autorelease];
        CHECK(windowFilter.pointPixelScale >= 1 && windowFilter.contentRect.size.height == 68);
        SCStreamConfiguration *config = [[[SCStreamConfiguration alloc] init] autorelease];
        config.width = 48; config.height = 32; config.showsCursor = NO;
        config.minimumFrameInterval = CMTimeMake(1, 2);
        config.sourceRect = CGRectMake(200, 300, 30, 20);
        __block unsigned screenshotCallbacks = 0;
        __block CGImageRef imageShot = NULL;
        [SCScreenshotManager captureImageWithFilter:windowFilter configuration:config
            completionHandler:^(CGImageRef value, NSError *failure) {
                CHECK(value && !failure);
                imageShot = CGImageRetain(value);
                __atomic_add_fetch(&screenshotCallbacks, 1, __ATOMIC_RELEASE);
            }];
        waitFor(^BOOL { return __atomic_load_n(&screenshotCallbacks, __ATOMIC_ACQUIRE) == 1; });
        CHECK(CGImageGetWidth(imageShot) == 48 && CGImageGetHeight(imageShot) == 32);

        [targetView fillWithColor:NSColor.greenColor];
        [target display];
        __block CMSampleBufferRef sampleShot = NULL;
        [SCScreenshotManager captureSampleBufferWithFilter:windowFilter configuration:config
            completionHandler:^(CMSampleBufferRef value, NSError *failure) {
                CHECK(value && !failure);
                sampleShot = (CMSampleBufferRef)CFRetain(value);
                __atomic_add_fetch(&screenshotCallbacks, 1, __ATOMIC_RELEASE);
            }];
        waitFor(^BOOL { return __atomic_load_n(&screenshotCallbacks, __ATOMIC_ACQUIRE) == 2; });

        // The retained image keeps the first capture's pixels after a new capture.
        CFDataRef imageData = CGDataProviderCopyData(CGImageGetDataProvider(imageShot));
        CHECK(imageData && CFDataGetLength(imageData) >= 32 * CGImageGetBytesPerRow(imageShot));
        const uint8_t *imagePixel = CFDataGetBytePtr(imageData) +
            16 * CGImageGetBytesPerRow(imageShot) + 24 * 4;
        CHECK(imagePixel[0] < 3 && imagePixel[1] < 3 && imagePixel[2] > 252 && imagePixel[3] > 252);
        CFRelease(imageData);
        CGImageRelease(imageShot);
        CHECK(CMSampleBufferDataIsReady(sampleShot));
        CVPixelBufferRef screenshotPixel = CMSampleBufferGetImageBuffer(sampleShot);
        CHECK(screenshotPixel && CVPixelBufferGetWidth(screenshotPixel) == 48 &&
              CVPixelBufferGetHeight(screenshotPixel) == 32 &&
              CVPixelBufferGetPixelFormatType(screenshotPixel) == kCVPixelFormatType_32BGRA);
        CHECK(CMSampleBufferGetPresentationTimeStamp(sampleShot).timescale == 1000000000);
        CHECK(!CVPixelBufferLockBaseAddress(screenshotPixel, kCVPixelBufferLock_ReadOnly));
        const uint8_t *samplePixel = (const uint8_t *)CVPixelBufferGetBaseAddress(screenshotPixel) +
            16 * CVPixelBufferGetBytesPerRow(screenshotPixel) + 24 * 4;
        CHECK(samplePixel[0] < 3 && samplePixel[1] > 252 && samplePixel[2] < 3 && samplePixel[3] > 252);
        CHECK(!CVPixelBufferUnlockBaseAddress(screenshotPixel, kCVPixelBufferLock_ReadOnly));
        CFRelease(sampleShot);

        SCStreamConfiguration *invalid = [[[SCStreamConfiguration alloc] init] autorelease];
        invalid.width = 16385;
        [SCScreenshotManager captureImageWithFilter:windowFilter configuration:invalid
            completionHandler:^(CGImageRef value, NSError *failure) {
                CHECK(!value && [failure.domain isEqualToString:SCStreamErrorDomain]);
                CHECK(failure.code == SCStreamErrorInvalidParameter);
                __atomic_add_fetch(&screenshotCallbacks, 1, __ATOMIC_RELEASE);
            }];
        waitFor(^BOOL { return __atomic_load_n(&screenshotCallbacks, __ATOMIC_ACQUIRE) == 3; });
        [targetView fillWithColor:NSColor.redColor];
        [target display];
        CaptureCheck *sink = [[CaptureCheck alloc] init];
        SCStream *stream = [[SCStream alloc] initWithFilter:windowFilter configuration:config delegate:sink];
        dispatch_queue_t outputQueue = dispatch_queue_create("mine.test.window-capture", DISPATCH_QUEUE_SERIAL);
        NSError *error = nil;
        CHECK([stream addStreamOutput:sink type:SCStreamOutputTypeScreen sampleHandlerQueue:outputQueue error:&error] && !error);
        __block int started = 0;
        [stream startCaptureWithCompletionHandler:^(NSError *failure) {
            if (failure) fprintf(stderr, "start: %s\n", failure.localizedDescription.UTF8String);
            CHECK(!failure);
            __atomic_store_n(&started, 1, __ATOMIC_RELEASE);
        }];
        waitFor(^BOOL { return __atomic_load_n(&started, __ATOMIC_ACQUIRE) &&
            (__atomic_load_n(&sink->colors, __ATOMIC_ACQUIRE) & 1); });
        [stream updateContentFilter:windowFilter completionHandler:^(NSError *failure) {
            CHECK(failure.code == SCStreamErrorAttemptToUpdateFilterState);
        }];
        // Immediately submit the final update while the blue window remains mapped.
        [targetView fillWithColor:NSColor.greenColor];
        [target display];
        waitFor(^BOOL { return (__atomic_load_n(&sink->colors, __ATOMIC_ACQUIRE) & 2) != 0; });
        [target close];
        waitFor(^BOOL { return __atomic_load_n(&sink->stopError, __ATOMIC_ACQUIRE) == SCStreamErrorNoCaptureSource; });
        __block int stopped = 0;
        [stream stopCaptureWithCompletionHandler:^(NSError *failure) {
            CHECK(!failure);
            __atomic_store_n(&stopped, 1, __ATOMIC_RELEASE);
        }];
        waitFor(^BOOL { return __atomic_load_n(&stopped, __ATOMIC_ACQUIRE); });
        CHECK(content.displays.count);
        SCContentFilter *displayFilter = [[[SCContentFilter alloc]
            initWithDisplay:content.displays[0] includingWindows:@[unselected]] autorelease];
        SCStream *unsupported = [[[SCStream alloc] initWithFilter:displayFilter configuration:config delegate:nil] autorelease];
        __block int rejected = 0;
        [unsupported startCaptureWithCompletionHandler:^(NSError *failure) {
            CHECK(failure.code == SCStreamErrorNoCaptureSource);
            __atomic_store_n(&rejected, 1, __ATOMIC_RELEASE);
        }];
        waitFor(^BOOL { return __atomic_load_n(&rejected, __ATOMIC_ACQUIRE); });
        CHECK(__atomic_load_n(&screenshotCallbacks, __ATOMIC_ACQUIRE) == 3);
        printf("ScreenCaptureKit window frames=%u colors=%u close=%d scale=%.0f screenshots=2 screenshotErrors=1\n",
            sink->frames, sink->colors, sink->stopError, windowFilter.pointPixelScale);
        [other close];
        [stream release];
        [sink release];
        dispatch_release(outputQueue);
        [target release];
        [other release];
        [content release];
    }
    return 0;
}
