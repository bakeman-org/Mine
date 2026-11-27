/* SPDX-License-Identifier: MIT */
#import <QuickLook/QuickLook.h>
#import <QuickLookThumbnailing/QuickLookThumbnailing.h>
#include <dispatch/dispatch.h>
#include <math.h>

NSErrorDomain const QLThumbnailErrorDomain = @"QLThumbnailErrorDomain";

@interface QLThumbnailGenerationRequest ()
@property(nonatomic, readonly) NSURL *mineFileURL;
@end

@implementation QLThumbnailGenerationRequest {
    NSURL *_mineFileURL;
}
@synthesize size = _size, scale = _scale, representationTypes = _representationTypes;
@synthesize minimumDimension = _minimumDimension, iconMode = _iconMode;

- (instancetype)initWithFileAtURL:(NSURL *)url
                            size:(CGSize)size
                           scale:(CGFloat)scale
             representationTypes:(QLThumbnailGenerationRequestRepresentationTypes)types {
    if ((self = [super init])) {
        _mineFileURL = [url copy];
        _size = size;
        _scale = scale;
        _representationTypes = types;
    }
    return self;
}
- (NSURL *)mineFileURL {
    return _mineFileURL;
}
- (id)copyWithZone:(NSZone *)zone {
    QLThumbnailGenerationRequest *copy = [[[self class] allocWithZone:zone]
        initWithFileAtURL:_mineFileURL size:_size scale:_scale representationTypes:_representationTypes];
    copy.minimumDimension = _minimumDimension;
    copy.iconMode = _iconMode;
    return copy;
}
+ (BOOL)supportsSecureCoding {
    return YES;
}
- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeObject:_mineFileURL forKey:@"MineThumbnailURL"];
    [coder encodeSize:_size forKey:@"MineThumbnailSize"];
    [coder encodeDouble:_scale forKey:@"MineThumbnailScale"];
    [coder encodeInt64:(int64_t)_representationTypes forKey:@"MineThumbnailTypes"];
    [coder encodeDouble:_minimumDimension forKey:@"MineThumbnailMinimumDimension"];
    [coder encodeBool:_iconMode forKey:@"MineThumbnailIconMode"];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    self = [self initWithFileAtURL:[coder decodeObjectOfClass:NSURL.class forKey:@"MineThumbnailURL"]
                             size:[coder decodeSizeForKey:@"MineThumbnailSize"]
                            scale:[coder decodeDoubleForKey:@"MineThumbnailScale"]
              representationTypes:(NSUInteger)[coder decodeInt64ForKey:@"MineThumbnailTypes"]];
    if (self) {
        _minimumDimension = [coder decodeDoubleForKey:@"MineThumbnailMinimumDimension"];
        _iconMode = [coder decodeBoolForKey:@"MineThumbnailIconMode"];
    }
    return self;
}
- (void)dealloc {
    [_mineFileURL release];
    [super dealloc];
}
@end

@interface QLThumbnailRepresentation ()
- (instancetype)mineInitWithImage:(CGImageRef)image type:(QLThumbnailRepresentationType)type;
@end

@implementation QLThumbnailRepresentation {
    CGImageRef _image;
    QLThumbnailRepresentationType _type;
}
- (instancetype)mineInitWithImage:(CGImageRef)image type:(QLThumbnailRepresentationType)type {
    if ((self = [super init])) {
        _image = CGImageRetain(image);
        _type = type;
    }
    return self;
}
- (CGImageRef)CGImage {
    return _image;
}
- (QLThumbnailRepresentationType)type {
    return _type;
}
- (void)dealloc {
    CGImageRelease(_image);
    [super dealloc];
}
@end

@interface MineThumbnailJob : NSObject {
@public
    QLThumbnailGenerationRequest *original;
    QLThumbnailGenerationRequest *snapshot;
    BOOL cancelled;
}
@end
@implementation MineThumbnailJob
- (void)dealloc {
    [original release];
    [snapshot release];
    [super dealloc];
}
@end

static NSError *thumbnailError(QLThumbnailError code, NSString *reason) {
    return [NSError errorWithDomain:QLThumbnailErrorDomain code:code
                          userInfo:@{NSLocalizedDescriptionKey: reason}];
}

static QLThumbnailRepresentation *generateThumbnail(QLThumbnailGenerationRequest *request,
                                                   NSError **error) {
    if (!request || !request.mineFileURL.fileURL || !isfinite(request.scale) || request.scale <= 0 ||
        !isfinite(request.size.width) || !isfinite(request.size.height) ||
        request.size.width <= 0 || request.size.height <= 0 ||
        !isfinite(request.minimumDimension) || request.minimumDimension < 0 ||
        ![request.mineFileURL checkResourceIsReachableAndReturnError:NULL]) {
        *error = thumbnailError(QLThumbnailErrorRequestInvalid, @"The thumbnail request is invalid.");
        return nil;
    }
    BOOL thumbnail = !!(request.representationTypes & QLThumbnailGenerationRequestRepresentationTypeThumbnail);
    BOOL icon = !!(request.representationTypes & QLThumbnailGenerationRequestRepresentationTypeIcon);
    if (!thumbnail && !icon) {
        *error = thumbnailError(QLThumbnailErrorNoCachedThumbnail, @"No cached thumbnail is available.");
        return nil;
    }
    NSDictionary *options = @{
        (id)kQLThumbnailOptionScaleFactorKey: @(request.scale),
        (id)kQLThumbnailOptionIconModeKey: @(request.iconMode || !thumbnail),
    };
    CGImageRef image = QLThumbnailImageCreate(NULL, (CFURLRef)request.mineFileURL,
                                             request.size, (CFDictionaryRef)options);
    if (!image) {
        *error = thumbnailError(QLThumbnailErrorGenerationFailed, @"The file thumbnail could not be generated.");
        return nil;
    }
    if (fmin(CGImageGetWidth(image), CGImageGetHeight(image)) < request.minimumDimension * request.scale) {
        CGImageRelease(image);
        *error = thumbnailError(QLThumbnailErrorGenerationFailed, @"The thumbnail cannot meet the minimum dimension.");
        return nil;
    }
    QLThumbnailRepresentationType type = thumbnail ? QLThumbnailRepresentationTypeThumbnail
                                                 : QLThumbnailRepresentationTypeIcon;
    QLThumbnailRepresentation *result = [[[QLThumbnailRepresentation alloc]
        mineInitWithImage:image type:type] autorelease];
    CGImageRelease(image);
    return result;
}

@implementation QLThumbnailGenerator {
    NSMutableArray *_jobs;
}
+ (instancetype)sharedGenerator {
    static QLThumbnailGenerator *generator;
    @synchronized(self) {
        if (!generator) generator = [self new];
    }
    return generator;
}
- (instancetype)init {
    if ((self = [super init])) _jobs = [NSMutableArray new];
    return self;
}
- (void)generateBestRepresentationForRequest:(QLThumbnailGenerationRequest *)request
                          completionHandler:(void (^)(QLThumbnailRepresentation *, NSError *))handler {
    if (!handler) return;
    MineThumbnailJob *job = [MineThumbnailJob new];
    if ([request isKindOfClass:QLThumbnailGenerationRequest.class]) {
        job->original = [request retain];
        job->snapshot = [request copy];
    }
    @synchronized(self) { [_jobs addObject:job]; }
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        @autoreleasepool {
            NSError *error = nil;
            QLThumbnailRepresentation *result = nil;
            BOOL cancelled;
            @synchronized(self) { cancelled = job->cancelled; }
            if (!cancelled) result = generateThumbnail(job->snapshot, &error);
            @synchronized(self) {
                cancelled = job->cancelled;
                [_jobs removeObjectIdenticalTo:job];
            }
            if (cancelled) {
                result = nil;
                error = thumbnailError(QLThumbnailErrorRequestCancelled, @"The thumbnail request was cancelled.");
            }
            handler(result, error);
        }
    });
    [job release];
}
- (void)cancelRequest:(QLThumbnailGenerationRequest *)request {
    @synchronized(self) {
        for (MineThumbnailJob *job in _jobs) {
            if (job->original == request) job->cancelled = YES;
        }
    }
}
- (void)dealloc {
    [_jobs release];
    [super dealloc];
}
@end
