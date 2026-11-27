/* SPDX-License-Identifier: MIT -- Wayland window and PipeWire display capture. */
#import <ScreenCaptureKit/ScreenCaptureKit.h>
#include <mine/display_abi.h>
#include <mine/screen_capture_abi.h>
#include <math.h>
#include <pthread.h>
#include <string.h>
#include <unistd.h>

NSErrorDomain const SCStreamErrorDomain = @"com.apple.ScreenCaptureKit.SCStreamErrorDomain";

static NSError *scError(SCStreamErrorCode code, NSString *message) {
    return [NSError errorWithDomain:SCStreamErrorDomain
                               code:code
                           userInfo:message ? @{NSLocalizedDescriptionKey: message} : nil];
}

@implementation SCRunningApplication {
    NSString *_bundleIdentifier, *_applicationName;
    pid_t _processID;
}
@synthesize bundleIdentifier = _bundleIdentifier, applicationName = _applicationName, processID = _processID;
- (instancetype)initWithBundleID:(NSString *)bundleID name:(NSString *)name pid:(pid_t)pid {
    if ((self = [super init])) {
        _bundleIdentifier = [bundleID copy];
        _applicationName = [name copy];
        _processID = pid;
    }
    return self;
}
- (void)dealloc { [_bundleIdentifier release]; [_applicationName release]; [super dealloc]; }
@end

@interface SCWindow ()
- (instancetype)initWithWindowInfo:(NSDictionary *)info application:(SCRunningApplication *)application scale:(float)scale;
- (float)minePointPixelScale;
@end
@implementation SCWindow {
    CGWindowID _windowID; CGRect _frame; NSString *_title; NSInteger _windowLayer;
    SCRunningApplication *_owningApplication; BOOL _onScreen, _active;
    float _scale;
}
@synthesize windowID = _windowID, frame = _frame, title = _title, windowLayer = _windowLayer,
            owningApplication = _owningApplication, onScreen = _onScreen, active = _active;
- (instancetype)initWithWindowInfo:(NSDictionary *)info application:(SCRunningApplication *)application scale:(float)scale {
    if ((self = [super init])) {
        _windowID = [info[(NSString *)kCGWindowNumber] unsignedIntValue];
        if (!_windowID || !CGRectMakeWithDictionaryRepresentation(
                (CFDictionaryRef)info[(NSString *)kCGWindowBounds], &_frame)) {
            [self release];
            return nil;
        }
        _title = [info[(NSString *)kCGWindowName] copy];
        _windowLayer = [info[(NSString *)kCGWindowLayer] integerValue];
        _owningApplication = [application retain];
        _onScreen = [info[(NSString *)kCGWindowIsOnscreen] boolValue];
        _active = _onScreen;
        _scale = scale;
    }
    return self;
}
- (float)minePointPixelScale { return _scale; }
- (void)dealloc { [_title release]; [_owningApplication release]; [super dealloc]; }
@end

@interface SCDisplay () {
@public CGDirectDisplayID _displayID; NSInteger _width, _height; CGRect _frame; float _scale;
}
- (instancetype)initWithDisplayInfo:(const struct mine_display_info *)info;
@end

@implementation SCDisplay
@synthesize displayID = _displayID, width = _width, height = _height, frame = _frame;
- (instancetype)initWithDisplayInfo:(const struct mine_display_info *)info {
    if ((self = [super init])) {
        _displayID = info->id;
        _width = (NSInteger)info->width;
        _height = (NSInteger)info->height;
        _frame = CGRectMake((CGFloat)info->x, (CGFloat)info->y, (CGFloat)info->width, (CGFloat)info->height);
        _scale = info->scale > 0 ? (float)info->scale : 1.0f;
    }
    return self;
}
@end

static void collectDisplay(const struct mine_display_info *info, void *opaque) {
    NSMutableArray *displays = (NSMutableArray *)opaque;
    SCDisplay *display = [[SCDisplay alloc] initWithDisplayInfo:info];
    if (display) { [displays addObject:display]; [display release]; }
}

@implementation SCShareableContent {
    NSArray<SCWindow *> *_windows; NSArray<SCDisplay *> *_displays; NSArray<SCRunningApplication *> *_applications;
}
@synthesize windows = _windows, displays = _displays, applications = _applications;
- (instancetype)initWithDisplays:(NSArray<SCDisplay *> *)displays windows:(NSArray<SCWindow *> *)windows applications:(NSArray<SCRunningApplication *> *)applications {
    if ((self = [super init])) {
        _displays = [displays copy] ?: @[]; _windows = [windows copy] ?: @[]; _applications = [applications copy] ?: @[];
    }
    return self;
}
+ (void)getShareableContentWithCompletionHandler:(void (^)(SCShareableContent *, NSError *))completionHandler {
    [self getShareableContentExcludingDesktopWindows:NO onScreenWindowsOnly:YES completionHandler:completionHandler];
}
+ (void)getShareableContentExcludingDesktopWindows:(BOOL)excludeDesktopWindows onScreenWindowsOnly:(BOOL)onScreenWindowsOnly completionHandler:(void (^)(SCShareableContent *, NSError *))completionHandler {
    if (!completionHandler) return;
    void (^copied)(SCShareableContent *, NSError *) = [completionHandler copy];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        @autoreleasepool {
            NSMutableArray<SCDisplay *> *displays = [NSMutableArray array];
            mine_visit_displays(collectDisplay, displays);
            NSProcessInfo *proc = [NSProcessInfo processInfo];
            SCRunningApplication *selfApp = [[[SCRunningApplication alloc]
                initWithBundleID:[[NSBundle mainBundle] bundleIdentifier] ?: @""
                            name:[proc processName] ?: @""
                             pid:[proc processIdentifier]] autorelease];
            CGWindowListOption options = onScreenWindowsOnly ? kCGWindowListOptionOnScreenOnly : kCGWindowListOptionAll;
            if (excludeDesktopWindows) options |= kCGWindowListExcludeDesktopElements;
            CFArrayRef descriptions = CGWindowListCopyWindowInfo(options, kCGNullWindowID);
            NSMutableArray *windows = [NSMutableArray array];
            for (NSDictionary *info in (NSArray *)descriptions) {
                if ([info[(NSString *)kCGWindowOwnerPID] intValue] != getpid() ||
                    [info[(NSString *)kCGWindowSharingState] unsignedIntValue] == kCGWindowSharingNone)
                    continue;
                CGRect bounds;
                if (!CGRectMakeWithDictionaryRepresentation((CFDictionaryRef)info[(NSString *)kCGWindowBounds], &bounds))
                    continue;
                float scale = 1;
                CGPoint center = CGPointMake(CGRectGetMidX(bounds), CGRectGetMidY(bounds));
                for (SCDisplay *display in displays)
                    if (CGRectContainsPoint(display.frame, center)) { scale = display->_scale; break; }
                SCWindow *window = [[[SCWindow alloc] initWithWindowInfo:info application:selfApp scale:scale] autorelease];
                if (window) [windows addObject:window];
            }
            if (descriptions) CFRelease(descriptions);
            SCShareableContent *content = [[[SCShareableContent alloc]
                initWithDisplays:displays windows:windows applications:selfApp ? @[selfApp] : @[]] autorelease];
            copied(content, nil);
        }
        [copied release];
    });
}
- (void)dealloc { [_windows release]; [_displays release]; [_applications release]; [super dealloc]; }
@end

@interface SCContentFilter () {
@public SCDisplay *_display; SCWindow *_window; CGRect _contentRect; float _pointPixelScale;
    BOOL _requiresWindowSelection;
}
@end
@implementation SCContentFilter
@synthesize contentRect = _contentRect, pointPixelScale = _pointPixelScale;
- (instancetype)initWithDesktopIndependentWindow:(SCWindow *)window {
    if ((self = [super init])) {
        _window = [window retain];
        _contentRect = window ? window.frame : CGRectZero;
        _pointPixelScale = window ? [window minePointPixelScale] : 1;
    }
    return self;
}
- (instancetype)initWithDisplay:(SCDisplay *)display {
    if ((self = [super init])) {
        _display = [display retain];
        _contentRect = display ? display.frame : CGRectZero;
        _pointPixelScale = (display && display->_scale > 0.0f) ? display->_scale : 1.0f;
    }
    return self;
}
- (instancetype)initWithDisplay:(SCDisplay *)display excludingWindows:(NSArray<SCWindow *> *)excluded {
    if ((self = [self initWithDisplay:display])) _requiresWindowSelection = excluded.count != 0;
    return self;
}
- (instancetype)initWithDisplay:(SCDisplay *)display includingWindows:(NSArray<SCWindow *> *)includedWindows {
    (void)includedWindows;
    if ((self = [self initWithDisplay:display])) _requiresWindowSelection = YES;
    return self;
}
- (instancetype)initWithDisplay:(SCDisplay *)display includingApplications:(NSArray<SCRunningApplication *> *)applications exceptingWindows:(NSArray<SCWindow *> *)exceptingWindows {
    (void)applications; (void)exceptingWindows;
    if ((self = [self initWithDisplay:display])) _requiresWindowSelection = YES;
    return self;
}
- (instancetype)initWithDisplay:(SCDisplay *)display excludingApplications:(NSArray<SCRunningApplication *> *)applications exceptingWindows:(NSArray<SCWindow *> *)exceptingWindows {
    if ((self = [self initWithDisplay:display]))
        _requiresWindowSelection = applications.count || exceptingWindows.count;
    return self;
}
- (void)dealloc { [_display release]; [_window release]; [super dealloc]; }
@end

@implementation SCStreamConfiguration
@synthesize width = _width, height = _height, minimumFrameInterval = _minimumFrameInterval,
            pixelFormat = _pixelFormat, scalesToFit = _scalesToFit, showsCursor = _showsCursor,
            queueDepth = _queueDepth, sourceRect = _sourceRect, destinationRect = _destinationRect,
            capturesAudio = _capturesAudio, sampleRate = _sampleRate, channelCount = _channelCount;
- (instancetype)init {
    if ((self = [super init])) {
        _minimumFrameInterval = CMTimeMake(1, 60);
        _pixelFormat = kCVPixelFormatType_32BGRA;
        _showsCursor = YES; _queueDepth = 3; _sampleRate = 48000; _channelCount = 2;
    }
    return self;
}
@end

@interface NSObject (MineScreenWindowRefresh)
+ (instancetype)sharedApplication;
- (id)windowWithWindowNumber:(NSInteger)number;
- (void)display;
@end

static NSError *captureError(int status, void *owner) {
    char message[512] = {0};
    if (owner) mine_host_capture_screen_error(owner, message, sizeof(message));
    SCStreamErrorCode code = SCStreamErrorFailedToStart;
    if (status == MINE_SCREEN_CANCELLED || status == MINE_CAPTURE_PERMISSION)
        code = SCStreamErrorUserDeclined;
    else if (status == MINE_CAPTURE_DISCONNECTED || status == MINE_CAPTURE_UNSUPPORTED)
        code = SCStreamErrorNoCaptureSource;
    else if (status == MINE_CAPTURE_INVALID)
        code = SCStreamErrorInvalidParameter;
    return scError(code, message[0] ? [NSString stringWithUTF8String:message] : @"The capture source is unavailable.");
}

static NSError *makeRequest(SCContentFilter *filter, SCStreamConfiguration *config, mine_screen_request *request) {
    SCWindow *window = filter ? filter->_window : nil;
    SCDisplay *display = filter ? filter->_display : nil;
    if (!window && !display)
        return scError(SCStreamErrorNoCaptureSource, @"Select a display or an application window.");
    if (filter->_requiresWindowSelection || (window && window.owningApplication.processID != getpid()))
        return scError(SCStreamErrorNoCaptureSource, @"This capture filter is unavailable on the host compositor.");
    if (!config || config.width > 16384 || config.height > 16384 || !CGRectIsEmpty(config.destinationRect))
        return scError(SCStreamErrorInvalidParameter, @"Invalid capture dimensions or destination rectangle.");

    CGRect bounds = window ? window.frame : display.frame;
    const double width = ceil(bounds.size.width), height = ceil(bounds.size.height);
    const double scale = filter.pointPixelScale;
    if (!isfinite(width) || !isfinite(height) || width < 1 || height < 1 ||
        !isfinite(bounds.origin.x) || !isfinite(bounds.origin.y) ||
        bounds.origin.x < INT32_MIN || bounds.origin.x > INT32_MAX ||
        bounds.origin.y < INT32_MIN || bounds.origin.y > INT32_MAX ||
        width * scale > 16384 || height * scale > 16384)
        return scError(SCStreamErrorInvalidParameter, @"Invalid capture source dimensions.");
    *request = (mine_screen_request){
        .struct_size = sizeof(*request),
        .logical_x = (int32_t)bounds.origin.x, .logical_y = (int32_t)bounds.origin.y,
        .logical_width = width, .logical_height = height,
        .preferred_pixel_width = ceil(width * scale), .preferred_pixel_height = ceil(height * scale),
        .output_width = (uint32_t)config.width, .output_height = (uint32_t)config.height,
        .pixel_format = config.pixelFormat ?: kCVPixelFormatType_32BGRA,
        .max_rate_numerator = 60, .max_rate_denominator = 1,
        .captures_cursor = config.showsCursor, .discards_late = 1,
    };
    CMTime interval = config.minimumFrameInterval;
    if (interval.timescale > 0 && interval.value > 0) {
        if (interval.value > UINT32_MAX)
            return scError(SCStreamErrorInvalidParameter, @"Invalid minimum frame interval.");
        request->max_rate_numerator = interval.timescale;
        request->max_rate_denominator = (uint32_t)interval.value;
    }
    if (window) {
        request->source_kind = MINE_SCREEN_SOURCE_OWN_WINDOW;
        request->window_id = window.windowID;
        return nil;
    }
    request->display_id = display.displayID;
    if (!request->display_id || CGGetOnlineDisplayList(0, NULL, &request->display_count) || !request->display_count)
        return scError(SCStreamErrorNoDisplayList, @"No active display was found.");
    CGRect crop = config.sourceRect;
    if (!CGRectIsEmpty(crop)) {
        if (!isfinite(crop.origin.x) || !isfinite(crop.origin.y) ||
            !isfinite(CGRectGetMaxX(crop)) || !isfinite(CGRectGetMaxY(crop)) ||
            crop.origin.x < 0 || crop.origin.y < 0 ||
            CGRectGetMaxX(crop) > width || CGRectGetMaxY(crop) > height)
            return scError(SCStreamErrorInvalidParameter, @"The source rectangle falls outside the display.");
        uint32_t x = floor(crop.origin.x * scale), y = floor(crop.origin.y * scale);
        uint32_t right = ceil(CGRectGetMaxX(crop) * scale), bottom = ceil(CGRectGetMaxY(crop) * scale);
        request->crop_x = x;
        request->crop_y_from_bottom = request->preferred_pixel_height - bottom;
        request->crop_width = right - x;
        request->crop_height = bottom - y;
    }
    return nil;
}

static void repaintWindow(CGWindowID windowID) {
    dispatch_async(dispatch_get_main_queue(), ^{
        id application = [NSClassFromString(@"NSApplication") sharedApplication];
        [[application windowWithWindowNumber:windowID] display];
    });
}

static CVPixelBufferRef copyPixelBuffer(const mine_screen_frame *frame, int32_t *status) {
    if (!frame->width || !frame->height) {
        *status = MINE_CAPTURE_INVALID;
        return NULL;
    }
    CVPixelBufferRef pixel = NULL;
    OSType format = frame->pixel_format ?: kCVPixelFormatType_32BGRA;
    if (CVPixelBufferCreate(NULL, frame->width, frame->height, format, NULL, &pixel) != kCVReturnSuccess || !pixel) {
        *status = MINE_CAPTURE_MEMORY;
        return NULL;
    }
    if (CVPixelBufferLockBaseAddress(pixel, 0) != kCVReturnSuccess) {
        *status = MINE_CAPTURE_INVALID;
        CVPixelBufferRelease(pixel);
        return NULL;
    }
    mine_screen_destination dests[3] = {0};
    size_t planes = CVPixelBufferGetPlaneCount(pixel);
    if (!planes) {
        dests[0].data = CVPixelBufferGetBaseAddress(pixel);
        dests[0].stride = CVPixelBufferGetBytesPerRow(pixel);
        dests[0].capacity = dests[0].stride * frame->height;
    } else {
        for (size_t i = 0; i < planes && i < 3; ++i) {
            dests[i].data = CVPixelBufferGetBaseAddressOfPlane(pixel, i);
            dests[i].stride = CVPixelBufferGetBytesPerRowOfPlane(pixel, i);
            dests[i].capacity = dests[i].stride * CVPixelBufferGetHeightOfPlane(pixel, i);
        }
    }
    *status = mine_host_capture_screen_frame_copy(frame->token, dests);
    CVPixelBufferUnlockBaseAddress(pixel, 0);
    if (*status) {
        CVPixelBufferRelease(pixel);
        return NULL;
    }
    return pixel;
}

static CMSampleBufferRef copySampleBuffer(CVPixelBufferRef pixel, const mine_screen_frame *frame) {
    CMVideoFormatDescriptionRef description = NULL;
    if (CMVideoFormatDescriptionCreateForImageBuffer(NULL, pixel, &description) != 0 || !description)
        return NULL;
    int64_t duration = frame->duration_nanoseconds > 0 ? frame->duration_nanoseconds : 16666667;
    CMSampleTimingInfo timing = {
        .duration = CMTimeMake(duration, 1000000000),
        .presentationTimeStamp = CMTimeMake(frame->pts_nanoseconds, 1000000000),
        .decodeTimeStamp = kCMTimeInvalid,
    };
    CMSampleBufferRef sample = NULL;
    OSStatus status = CMSampleBufferCreateReadyWithImageBuffer(NULL, pixel, description, &timing, &sample);
    CFRelease(description);
    if (status != 0 && sample) CFRelease(sample);
    return status == 0 ? sample : NULL;
}

@implementation SCStream {
    SCContentFilter *_filter;
    SCStreamConfiguration *_config;
    __weak id<SCStreamDelegate> _delegate;
    id<SCStreamOutput> _screenOutput;
    dispatch_queue_t _screenQueue;
    void *_hostOwner;
    BOOL _running;
    BOOL _hasThread;
    BOOL _stopping;
    pthread_t _pumpThread;
    NSUInteger _deliveryDepth, _pendingDelivery, _generation;
}

static void *scPumpFrames(void *ctx) {
    SCStream *stream = (SCStream *)ctx;
    for (;;) {
        void *owner = NULL;
        id<SCStreamOutput> output = nil;
        dispatch_queue_t queue = NULL;
        NSUInteger generation = 0;
        @synchronized(stream) {
            if (!stream->_running || !stream->_hostOwner) break;
            owner = stream->_hostOwner;
            generation = stream->_generation;
            output = [stream->_screenOutput retain];
            queue = stream->_screenQueue;
            if (queue) dispatch_retain(queue);
        }
        mine_screen_frame frame;
        memset(&frame, 0, sizeof(frame));
        int32_t rc = mine_host_capture_screen_next(owner, 100, &frame);
        if (rc == MINE_SCREEN_TIMEOUT) {
            [output release];
            if (queue) dispatch_release(queue);
            continue;
        }
        if (rc != 0) {
            [output release];
            if (queue) dispatch_release(queue);
            @autoreleasepool {
                id<SCStreamDelegate> del = nil;
                @synchronized(stream) {
                    if (stream->_running && rc != MINE_SCREEN_CANCELLED)
                        del = stream->_delegate;
                    stream->_running = NO;
                }
                if (del && [del respondsToSelector:@selector(stream:didStopWithError:)]) {
                    NSError *error = captureError(rc, owner);
                    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                        [del stream:stream didStopWithError:error];
                    });
                }
            }
            break;
        }
        BOOL admit = NO, submitted = NO;
        @synchronized(stream) {
            if (stream->_running && output && queue && stream->_screenOutput == output &&
                stream->_pendingDelivery < stream->_deliveryDepth) {
                ++stream->_pendingDelivery;
                admit = YES;
            }
        }
        @autoreleasepool {
            if (admit && [output respondsToSelector:@selector(stream:didOutputSampleBuffer:ofType:)]) {
                int32_t status;
                CVPixelBufferRef pixel = copyPixelBuffer(&frame, &status);
                if (pixel) {
                    CMSampleBufferRef sample = copySampleBuffer(pixel, &frame);
                    CVPixelBufferRelease(pixel);
                    if (sample) {
                        submitted = YES;
                        [output retain];
                        [stream retain];
                        dispatch_async(queue, ^{
                            @try { @autoreleasepool {
                                BOOL deliver;
                                @synchronized(stream) {
                                    deliver = stream->_running && generation == stream->_generation &&
                                        stream->_screenOutput == output;
                                }
                                if (deliver)
                                    [output stream:stream didOutputSampleBuffer:sample ofType:SCStreamOutputTypeScreen];
                            } } @finally {
                                @synchronized(stream) { --stream->_pendingDelivery; }
                                CFRelease(sample);
                                [output release];
                                [stream release];
                            }
                        });
                    }
                }
            }
        }
        if (admit && !submitted) @synchronized(stream) { --stream->_pendingDelivery; }
        mine_host_capture_screen_frame_release(frame.token);
        [output release];
        if (queue) dispatch_release(queue);
    }
    return NULL;
}

- (instancetype)initWithFilter:(SCContentFilter *)contentFilter configuration:(SCStreamConfiguration *)streamConfig delegate:(id<SCStreamDelegate>)delegate {
    if ((self = [super init])) {
        _filter = [contentFilter retain]; _config = [streamConfig retain]; _delegate = delegate;
    }
    return self;
}
- (BOOL)addStreamOutput:(id<SCStreamOutput>)output type:(SCStreamOutputType)type sampleHandlerQueue:(dispatch_queue_t)sampleHandlerQueue error:(NSError **)error {
    if (error) *error = nil;
    if (!output) {
        if (error) *error = scError(SCStreamErrorInvalidParameter, @"Stream output must not be nil.");
        return NO;
    }
    @synchronized(self) {
        if (type == SCStreamOutputTypeScreen) {
            [_screenOutput release];
            _screenOutput = [output retain];
            if (_screenQueue) dispatch_release(_screenQueue);
            _screenQueue = sampleHandlerQueue ? sampleHandlerQueue : dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0);
            dispatch_retain(_screenQueue);
        }
    }
    return YES;
}
- (BOOL)removeStreamOutput:(id<SCStreamOutput>)output type:(SCStreamOutputType)type error:(NSError **)error {
    if (error) *error = nil;
    @synchronized(self) {
        if (type == SCStreamOutputTypeScreen && _screenOutput == output) {
            [_screenOutput release]; _screenOutput = nil;
            if (_screenQueue) { dispatch_release(_screenQueue); _screenQueue = nil; }
        }
    }
    return YES;
}
- (void)startCaptureWithCompletionHandler:(void (^)(NSError *))completionHandler {
    void (^copied)(NSError *) = [completionHandler copy];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        @autoreleasepool {
            NSError *err = nil;
            CGWindowID repaint = 0;
            @synchronized(self) {
                if (_running || _hostOwner || _stopping) {
                    err = scError(SCStreamErrorAttemptToStartStreamState, @"Stream is already active.");
                } else {
                    mine_screen_request request = {0};
                    err = makeRequest(_filter, _config, &request);
                    if (!err) {
                        int status = mine_host_capture_screen_create(&_hostOwner);
                        if (!status) status = mine_host_capture_screen_start(_hostOwner, &request);
                        if (!status) {
                            _deliveryDepth = MAX(1, MIN(8, _config.queueDepth));
                            ++_generation;
                            _running = YES;
                            _hasThread = pthread_create(&_pumpThread, NULL, scPumpFrames, self) == 0;
                            if (!_hasThread) { _running = NO; status = MINE_CAPTURE_MEMORY; }
                        }
                        if (status) {
                            err = captureError(status, _hostOwner);
                            mine_host_capture_screen_close(_hostOwner);
                            _hostOwner = NULL;
                        } else if (request.source_kind == MINE_SCREEN_SOURCE_OWN_WINDOW)
                            repaint = request.window_id;
                    }
                }
            }
            if (repaint) repaintWindow(repaint);
            if (copied) copied(err);
        }
        [copied release];
    });
}
- (void)stopCaptureWithCompletionHandler:(void (^)(NSError *))completionHandler {
    void (^copied)(NSError *) = [completionHandler copy];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        @autoreleasepool {
            BOOL join = NO;
            pthread_t thread = {0};
            NSError *error = nil;
            @synchronized(self) {
                if (_stopping || !_hostOwner) {
                    error = scError(SCStreamErrorAttemptToStopStreamState, @"Stream is not active.");
                } else {
                    _stopping = YES;
                    _running = NO;
                    ++_generation;
                    mine_host_capture_screen_stop(_hostOwner);
                    if (_hasThread) { join = YES; thread = _pumpThread; _hasThread = NO; }
                }
            }
            if (join) pthread_join(thread, NULL);
            if (!error) @synchronized(self) {
                mine_host_capture_screen_close(_hostOwner);
                _hostOwner = NULL;
                _stopping = NO;
            }
            if (copied) copied(error);
        }
        [copied release];
    });
}
- (void)updateContentFilter:(SCContentFilter *)contentFilter completionHandler:(void (^)(NSError *))completionHandler {
    NSError *error = nil;
    @synchronized(self) {
        if (_hostOwner) error = scError(SCStreamErrorAttemptToUpdateFilterState, @"Stop the stream before changing the capture source.");
        else if (!contentFilter) error = scError(SCStreamErrorInvalidParameter, @"A capture filter is required.");
        else if (_filter != contentFilter) { [_filter release]; _filter = [contentFilter retain]; }
    }
    if (completionHandler) completionHandler(error);
}
- (void)updateConfiguration:(SCStreamConfiguration *)streamConfig completionHandler:(void (^)(NSError *))completionHandler {
    NSError *error = nil;
    @synchronized(self) {
        if (_hostOwner) error = scError(SCStreamErrorAttemptToConfigState, @"Stop the stream before changing its configuration.");
        else if (!streamConfig) error = scError(SCStreamErrorInvalidParameter, @"A stream configuration is required.");
        else if (_config != streamConfig) { [_config release]; _config = [streamConfig retain]; }
    }
    if (completionHandler) completionHandler(error);
}
- (void)dealloc {
    _running = NO;
    if (_hostOwner) mine_host_capture_screen_stop(_hostOwner);
    if (_hasThread) { pthread_join(_pumpThread, NULL); _hasThread = NO; }
    if (_hostOwner) { mine_host_capture_screen_close(_hostOwner); _hostOwner = NULL; }
    [_filter release]; [_config release]; [_screenOutput release];
    if (_screenQueue) dispatch_release(_screenQueue);
    [super dealloc];
}
@end

static void releaseScreenshotPixels(void *owner, const void *bytes, size_t size) {
    (void)bytes;
    (void)size;
    CVPixelBufferRef pixel = owner;
    CVPixelBufferUnlockBaseAddress(pixel, kCVPixelBufferLock_ReadOnly);
    CVPixelBufferRelease(pixel);
}

static CGImageRef copyScreenshotImage(CVPixelBufferRef pixel) {
    if (CVPixelBufferLockBaseAddress(pixel, kCVPixelBufferLock_ReadOnly) != kCVReturnSuccess)
        return NULL;
    size_t width = CVPixelBufferGetWidth(pixel);
    size_t height = CVPixelBufferGetHeight(pixel);
    size_t stride = CVPixelBufferGetBytesPerRow(pixel);
    const void *bytes = CVPixelBufferGetBaseAddress(pixel);
    if (!bytes || !width || !height || width > SIZE_MAX / 4 ||
        stride < width * 4 || stride > SIZE_MAX / height) {
        CVPixelBufferUnlockBaseAddress(pixel, kCVPixelBufferLock_ReadOnly);
        return NULL;
    }
    // Keep the frame's guest buffer alive as long as the image reads it.
    CGDataProviderRef provider = CGDataProviderCreateWithData(
        CVPixelBufferRetain(pixel), bytes, stride * height, releaseScreenshotPixels);
    if (!provider) {
        releaseScreenshotPixels(pixel, bytes, stride * height);
        return NULL;
    }
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGImageRef image = space ? CGImageCreate(width, height, 8, 32, stride, space,
        kCGBitmapByteOrder32Little | kCGImageAlphaPremultipliedFirst,
        provider, NULL, false, kCGRenderingIntentDefault) : NULL;
    if (space) CGColorSpaceRelease(space);
    CGDataProviderRelease(provider);
    return image;
}

typedef void (^MineScreenshotReply)(CVPixelBufferRef, const mine_screen_frame *, NSError *);

static void captureScreenshotFrame(SCContentFilter *filter, SCStreamConfiguration *config,
                                   BOOL forImage, MineScreenshotReply reply) {
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        @autoreleasepool {
            mine_screen_request request = {0};
            mine_screen_frame frame = {0};
            void *owner = NULL;
            CVPixelBufferRef pixel = NULL;
            NSError *error = makeRequest(filter, config, &request);
            @try {
                if (!error) {
                    if (forImage) request.pixel_format = kCVPixelFormatType_32BGRA;
                    int32_t status = mine_host_capture_screen_create(&owner);
                    if (!status) status = mine_host_capture_screen_start(owner, &request);
                    if (!status) {
                        if (request.source_kind == MINE_SCREEN_SOURCE_OWN_WINDOW)
                            repaintWindow(request.window_id);
                        status = mine_host_capture_screen_next(owner, 3000, &frame);
                    }
                    if (!status) pixel = copyPixelBuffer(&frame, &status);
                    if (status == MINE_SCREEN_TIMEOUT)
                        error = scError(SCStreamErrorFailedToStart, @"The capture source returned no frame before timing out.");
                    else if (status)
                        error = captureError(status, owner);
                }
            } @finally {
                if (frame.token) mine_host_capture_screen_frame_release(frame.token);
                if (owner) mine_host_capture_screen_close(owner);
            }
            @try {
                reply(pixel, &frame, error);
            } @finally {
                if (pixel) CVPixelBufferRelease(pixel);
            }
        }
    });
}

@implementation SCScreenshotManager
+ (void)captureImageWithFilter:(SCContentFilter *)contentFilter
                 configuration:(SCStreamConfiguration *)configuration
             completionHandler:(void (^)(CGImageRef, NSError *))completionHandler {
    if (!completionHandler) return;
    captureScreenshotFrame(contentFilter, configuration, YES,
        ^(CVPixelBufferRef pixel, const mine_screen_frame *frame, NSError *error) {
            (void)frame;
            CGImageRef image = pixel ? copyScreenshotImage(pixel) : NULL;
            @try {
                if (!image && !error)
                    error = scError(SCStreamErrorInternalError, @"Could not create the captured image.");
                completionHandler(image, error);
            } @finally {
                if (image) CGImageRelease(image);
            }
        });
}

+ (void)captureSampleBufferWithFilter:(SCContentFilter *)contentFilter
                       configuration:(SCStreamConfiguration *)configuration
                   completionHandler:(void (^)(CMSampleBufferRef, NSError *))completionHandler {
    if (!completionHandler) return;
    captureScreenshotFrame(contentFilter, configuration, NO,
        ^(CVPixelBufferRef pixel, const mine_screen_frame *frame, NSError *error) {
            CMSampleBufferRef sample = pixel ? copySampleBuffer(pixel, frame) : NULL;
            @try {
                if (!sample && !error)
                    error = scError(SCStreamErrorInternalError, @"Could not create the captured sample buffer.");
                completionHandler(sample, error);
            } @finally {
                if (sample) CFRelease(sample);
            }
        });
}
@end
