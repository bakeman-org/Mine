/* SPDX-License-Identifier: MIT */
#import "MineAVScreenCaptureInternal.h"
#import "MineAVStillImageInternal.h"
#import <CoreImage/CoreImage.h>
#import <ImageIO/ImageIO.h>
#include <math.h>

@interface AVCapturePhotoSettings ()
- (instancetype)mineInitWithFormat:(NSDictionary *)format;
- (BOOL)mineClaim;
@end

@implementation AVCapturePhotoSettings {
    BOOL _used;
}

+ (instancetype)photoSettings { return [self photoSettingsWithFormat:nil]; }
+ (instancetype)photoSettingsWithFormat:(NSDictionary *)format {
    return [[[self alloc] mineInitWithFormat:format] autorelease];
}
+ (instancetype)photoSettingsFromPhotoSettings:(AVCapturePhotoSettings *)settings {
    if (![settings isKindOfClass:AVCapturePhotoSettings.class])
        MineAVCaptureRaise(NSInvalidArgumentException, @"Photo settings are required.");
    AVCapturePhotoSettings *copy = [self photoSettingsWithFormat:settings.format];
    copy.flashMode = settings.flashMode;
    return copy;
}

- (instancetype)init { return [self mineInitWithFormat:nil]; }
- (instancetype)mineInitWithFormat:(NSDictionary *)format {
    if (format && ![format isKindOfClass:NSDictionary.class]) {
        [self release];
        MineAVCaptureRaise(NSInvalidArgumentException, @"The photo format must be a dictionary.");
    }
    if ((self = [super init])) {
        static int64_t nextIdentifier;
        _uniqueID = __atomic_add_fetch(&nextIdentifier, 1, __ATOMIC_RELAXED);
        _format = [format ? format : @{AVVideoCodecKey:AVVideoCodecTypeJPEG} copy];
    }
    return self;
}

- (BOOL)mineClaim {
    @synchronized(self) {
        if (_used) return NO;
        _used = YES;
        return YES;
    }
}
- (void)dealloc { [_format release]; [super dealloc]; }
@end

@interface AVCaptureResolvedPhotoSettings ()
- (instancetype)mineInitWithIdentifier:(int64_t)identifier pixelBuffer:(CVPixelBufferRef)pixel;
@end

@implementation AVCaptureResolvedPhotoSettings
- (instancetype)mineInitWithIdentifier:(int64_t)identifier pixelBuffer:(CVPixelBufferRef)pixel {
    if ((self = [super init])) {
        _uniqueID = identifier;
        if (pixel)
            _photoDimensions = (CMVideoDimensions){(int32_t)CVPixelBufferGetWidth(pixel),
                                                  (int32_t)CVPixelBufferGetHeight(pixel)};
    }
    return self;
}
- (NSInteger)expectedPhotoCount { return 1; }
@end

@interface AVCapturePhoto ()
- (instancetype)mineInitWithSettings:(AVCaptureResolvedPhotoSettings *)settings timestamp:(CMTime)timestamp
                       pixelBuffer:(CVPixelBufferRef)pixel data:(NSData *)data;
@end

@implementation AVCapturePhoto {
    NSData *_data;
    CGImageRef _image;
}
- (instancetype)mineInitWithSettings:(AVCaptureResolvedPhotoSettings *)settings timestamp:(CMTime)timestamp
                       pixelBuffer:(CVPixelBufferRef)pixel data:(NSData *)data {
    if ((self = [super init])) {
        _resolvedSettings = [settings retain];
        _timestamp = timestamp;
        _pixelBuffer = pixel ? CVPixelBufferRetain(pixel) : NULL;
        _data = [data copy];
    }
    return self;
}
- (NSInteger)photoCount { return 1; }
- (BOOL)isRawPhoto { return NO; }
- (NSData *)fileDataRepresentation { return _data; }
- (CGImageRef)CGImageRepresentation {
    @synchronized(self) {
        if (!_image && _pixelBuffer) _image = MineCaptureCopyFrameImage(_pixelBuffer);
        if (!_image && _data) {
            CGImageSourceRef source = CGImageSourceCreateWithData((CFDataRef)_data, NULL);
            if (source) {
                _image = CGImageSourceCreateImageAtIndex(source, 0, NULL);
                CFRelease(source);
            }
        }
        return _image;
    }
}
- (void)dealloc {
    if (_image) CGImageRelease(_image);
    if (_pixelBuffer) CVPixelBufferRelease(_pixelBuffer);
    [_data release];
    [_resolvedSettings release];
    [super dealloc];
}
@end

@interface MinePhotoCapture : NSObject {
  @public
    id<AVCapturePhotoCaptureDelegate> delegate;
    NSNumber *quality;
    int64_t identifier;
    BOOL compressed;
}
@end
@implementation MinePhotoCapture
- (void)dealloc { [delegate release]; [quality release]; [super dealloc]; }
@end

static BOOL validPhotoFormat(NSDictionary *format, BOOL *compressed, NSNumber **quality) {
    id codec = format[AVVideoCodecKey], pixel = format[(id)kCVPixelBufferPixelFormatTypeKey];
    if (!codec && [pixel isKindOfClass:NSNumber.class] &&
        [pixel isEqual:@(kCVPixelFormatType_32BGRA)] && format.count == 1) {
        *compressed = NO;
        return YES;
    }
    if (pixel || ![codec isEqual:AVVideoCodecTypeJPEG]) return NO;
    id properties = format[AVVideoCompressionPropertiesKey];
    if ((!properties && format.count != 1) ||
        (properties && (![properties isKindOfClass:NSDictionary.class] || format.count != 2 || [properties count] != 1)))
        return NO;
    if (properties) {
        id value = properties[AVVideoQualityKey];
        if (![value isKindOfClass:NSNumber.class]) return NO;
        double amount = [value doubleValue];
        if (!isfinite(amount) || amount < 0 || amount > 1) return NO;
        *quality = value;
    }
    *compressed = YES;
    return YES;
}

static CVPixelBufferRef copyBGRAFrame(CVPixelBufferRef source) {
    if (CVPixelBufferGetPixelFormatType(source) == kCVPixelFormatType_32BGRA)
        return CVPixelBufferRetain(source);
    CVPixelBufferRef converted = NULL;
    CIImage *image = [CIImage imageWithCVPixelBuffer:source];
    if (!image || CVPixelBufferCreate(NULL, CVPixelBufferGetWidth(source), CVPixelBufferGetHeight(source),
                                      kCVPixelFormatType_32BGRA, NULL, &converted)) return NULL;
    @try {
        [[CIContext contextWithOptions:nil] render:image toCVPixelBuffer:converted];
    } @catch (NSException *exception) {
        (void)exception;
        CVPixelBufferRelease(converted);
        return NULL;
    }
    return converted;
}

@implementation AVCapturePhotoOutput {
    NSMutableArray<MinePhotoCapture *> *_pendingPhotos;
    dispatch_queue_t _photoQueue;
    uint64_t _generation;
}

- (instancetype)init {
    if ((self = [super init])) {
        _pendingPhotos = [NSMutableArray new];
        _photoQueue = dispatch_queue_create("Mine photo capture", DISPATCH_QUEUE_SERIAL);
    }
    return self;
}

- (NSArray *)mineMediaTypes { return @[AVMediaTypeVideo]; }
- (NSArray *)availablePhotoCodecTypes { return @[AVVideoCodecTypeJPEG]; }
- (NSArray *)availablePhotoPixelFormatTypes { return @[@(kCVPixelFormatType_32BGRA)]; }
- (NSArray *)supportedFlashModes { return @[@(AVCaptureFlashModeOff)]; }

- (void)capturePhotoWithSettings:(AVCapturePhotoSettings *)settings delegate:(id<AVCapturePhotoCaptureDelegate>)delegate {
    if (![settings isKindOfClass:AVCapturePhotoSettings.class] ||
        ![delegate respondsToSelector:@selector(captureOutput:didFinishProcessingPhoto:error:)])
        MineAVCaptureRaise(NSInvalidArgumentException, @"Photo settings and a photo processing delegate are required.");
    BOOL compressed = NO;
    NSNumber *quality = nil;
    if (settings.flashMode != AVCaptureFlashModeOff || !validPhotoFormat(settings.format, &compressed, &quality))
        MineAVCaptureRaise(NSInvalidArgumentException, @"The requested photo format or flash mode is unavailable.");

    uint64_t generation;
    @synchronized(self) { generation = _generation; }
    AVCaptureConnection *connection = [self connectionWithMediaType:AVMediaTypeVideo];
    if (![connection mineAllowsMediaType:AVMediaTypeVideo])
        MineAVCaptureRaise(NSInvalidArgumentException, @"The photo output has no active video capture connection.");
    @synchronized(self) {
        if (generation != _generation)
            MineAVCaptureRaise(NSInvalidArgumentException, @"The photo output's video capture connection stopped.");
        if (![settings mineClaim])
            MineAVCaptureRaise(NSInvalidArgumentException, @"Each photo capture requires a new settings object.");
        MinePhotoCapture *request = [MinePhotoCapture new];
        request->delegate = [delegate retain];
        request->identifier = settings.uniqueID;
        request->compressed = compressed;
        request->quality = [quality retain];
        [_pendingPhotos addObject:request];
        [request release];
    }
}

- (void)mineFinishCapture:(MinePhotoCapture *)request sample:(CMSampleBufferRef)sample {
    CVPixelBufferRef pixel = sample ? CMSampleBufferGetImageBuffer(sample) : NULL;
    AVCaptureResolvedPhotoSettings *settings = [[[AVCaptureResolvedPhotoSettings alloc]
        mineInitWithIdentifier:request->identifier pixelBuffer:pixel] autorelease];
    id<AVCapturePhotoCaptureDelegate> delegate = request->delegate;
    NSError *error = nil;
    NSData *data = nil;
    CVPixelBufferRef uncompressed = NULL;
    if (pixel) {
        if ([delegate respondsToSelector:@selector(captureOutput:willBeginCaptureForResolvedSettings:)])
            [delegate captureOutput:self willBeginCaptureForResolvedSettings:settings];
        if ([delegate respondsToSelector:@selector(captureOutput:willCapturePhotoForResolvedSettings:)])
            [delegate captureOutput:self willCapturePhotoForResolvedSettings:settings];
        if ([delegate respondsToSelector:@selector(captureOutput:didCapturePhotoForResolvedSettings:)])
            [delegate captureOutput:self didCapturePhotoForResolvedSettings:settings];
        if (request->compressed) data = MineCaptureJPEGData(pixel, request->quality);
        else uncompressed = copyBGRAFrame(pixel);
        if (!data && !uncompressed) error = MineCaptureError(MINE_CAPTURE_IO, nil, @"Process the captured photo");
    } else {
        error = MineCaptureError(MINE_CAPTURE_CANCELLED, nil, @"Capture stopped before the next photo frame");
    }

    AVCapturePhoto *photo = [[[AVCapturePhoto alloc] mineInitWithSettings:settings
        timestamp:sample ? CMSampleBufferGetPresentationTimeStamp(sample) : kCMTimeInvalid
        pixelBuffer:uncompressed data:data] autorelease];
    if (uncompressed) CVPixelBufferRelease(uncompressed);
    [delegate captureOutput:self didFinishProcessingPhoto:photo error:error];
    if ([delegate respondsToSelector:@selector(captureOutput:didFinishCaptureForResolvedSettings:error:)])
        [delegate captureOutput:self didFinishCaptureForResolvedSettings:settings error:error];
}

- (BOOL)mineDeliver:(CMSampleBufferRef)sample {
    if (!CMSampleBufferGetImageBuffer(sample)) return YES;
    @synchronized(self) {
        if (!_pendingPhotos.count) return YES;
    }
    if (![[self connectionWithMediaType:AVMediaTypeVideo] mineAllowsMediaType:AVMediaTypeVideo]) return YES;
    MinePhotoCapture *request;
    @synchronized(self) {
        request = [_pendingPhotos.firstObject retain];
        if (request) [_pendingPhotos removeObjectAtIndex:0];
    }
    if (request) {
        CFRetain(sample);
        dispatch_async(_photoQueue, ^{ @autoreleasepool {
            @try { [self mineFinishCapture:request sample:sample]; }
            @finally { CFRelease(sample); }
        }});
        [request release];
    }
    return YES;
}

- (void)mineStopDelivery {
    NSArray<MinePhotoCapture *> *stopped;
    @synchronized(self) {
        ++_generation;
        stopped = [_pendingPhotos copy];
        [_pendingPhotos removeAllObjects];
    }
    if (stopped.count) dispatch_async(_photoQueue, ^{ @autoreleasepool {
        for (MinePhotoCapture *request in stopped) [self mineFinishCapture:request sample:NULL];
    }});
    [stopped release];
}

- (void)dealloc {
    [_pendingPhotos release];
    dispatch_release(_photoQueue);
    [super dealloc];
}
@end
