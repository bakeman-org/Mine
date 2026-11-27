/* SPDX-License-Identifier: MIT -- V4L2/ALSA device identity and V4L2 mode metadata. */
#import "MineAVCaptureInternal.h"
#include <dispatch/dispatch.h>
#include <limits.h>

AVMediaType const AVMediaTypeAudio=@"soun", AVMediaTypeVideo=@"vide", AVMediaTypeMuxed=@"muxx";
AVCaptureDeviceType const AVCaptureDeviceTypeExternal = @"AVCaptureDeviceTypeExternal";
AVCaptureDeviceType const AVCaptureDeviceTypeExternalUnknown = @"AVCaptureDeviceTypeExternalUnknown";
AVCaptureDeviceType const AVCaptureDeviceTypeBuiltInWideAngleCamera = @"AVCaptureDeviceTypeBuiltInWideAngleCamera";
AVCaptureDeviceType const AVCaptureDeviceTypeMicrophone = @"AVCaptureDeviceTypeMicrophone";
AVCaptureDeviceType const AVCaptureDeviceTypeBuiltInMicrophone = @"AVCaptureDeviceTypeBuiltInMicrophone";
NSError *MineCaptureError(int32_t status, AVCaptureDevice *device, NSString *operation) {
    NSString *reason;
    switch (status) {
    case MINE_CAPTURE_PERMISSION: reason=@"The operating system denied access to this capture device.";break;
    case MINE_CAPTURE_BUSY: reason=@"The capture device is already locked for configuration.";break;
    case MINE_CAPTURE_DISCONNECTED: reason=@"The capture device is no longer connected.";break;
    case MINE_CAPTURE_INVALID: reason=@"The capture device or requested configuration is invalid.";break;
    case MINE_CAPTURE_UNSUPPORTED: reason=@"The device does not support this operation or configuration.";break;
    case MINE_CAPTURE_MEMORY: reason=@"The capture operation could not allocate memory.";break;
    default: reason=@"The capture device could not complete the operation.";break;
    }
    NSMutableDictionary *info=[NSMutableDictionary dictionaryWithObject:
        [NSString stringWithFormat:@"%@: %@",operation,reason] forKey:NSLocalizedDescriptionKey];
    if (device) [info setObject:device forKey:AVErrorDeviceKey];
    NSInteger code=status==MINE_CAPTURE_DISCONNECTED?-11814:status==MINE_CAPTURE_PERMISSION?-11852:-11800;
    return [NSError errorWithDomain:AVFoundationErrorDomain code:code userInfo:info];
}
static CMTime duration(uint32_t numerator,uint32_t denominator) {
    return numerator && denominator && denominator<=INT_MAX?CMTimeMake(numerator,(int32_t)denominator):kCMTimeInvalid;
}
@implementation AVFrameRateRange {
    CMTime _minimumDuration,_maximumDuration;
}
- (instancetype)mineInitWithFormat:(const mine_capture_video_format *)format {
    if ((self=[super init])) {
        _minimumDuration=duration(format->min_duration_numerator,format->min_duration_denominator);
        _maximumDuration=duration(format->max_duration_numerator,format->max_duration_denominator);
        if (!(_minimumDuration.flags&1) || !(_maximumDuration.flags&1) || CMTimeCompare(_minimumDuration,_maximumDuration)>0) {
            [self release];return nil;
        }
    }
    return self;
}
- (CMTime)minFrameDuration { return _minimumDuration; }
- (CMTime)maxFrameDuration { return _maximumDuration; }
- (double)minFrameRate { return (double)_maximumDuration.timescale/_maximumDuration.value; }
- (double)maxFrameRate { return (double)_minimumDuration.timescale/_minimumDuration.value; }
@end

@implementation AVCaptureDeviceFormat {
    NSString *_identifier;
    mine_capture_video_format _native;
    CMVideoFormatDescriptionRef _description;
    NSMutableArray *_rates;
}
- (instancetype)mineInitWithIdentifier:(NSString *)identifier format:(const mine_capture_video_format *)format {
    if ((self=[super init])) {
        _identifier=[identifier copy];_native=*format;_rates=[NSMutableArray new];
        if (CMVideoFormatDescriptionCreate(NULL,format->pixel_format,format->width,format->height,NULL,&_description)) {
            [self release];return nil;
        }
        [self mineAddFrameRate:format];
    }
    return self;
}
- (void)mineAddFrameRate:(const mine_capture_video_format *)format {
    AVFrameRateRange *rate=[[AVFrameRateRange alloc] mineInitWithFormat:format];
    if (!rate) return;
    for (AVFrameRateRange *existing in _rates) {
        if (!CMTimeCompare(existing.minFrameDuration,rate.minFrameDuration) &&
            !CMTimeCompare(existing.maxFrameDuration,rate.maxFrameDuration)) { [rate release];return; }
    }
    [_rates addObject:rate];[rate release];
}
- (NSString *)mineDeviceIdentifier { return _identifier; }
- (const mine_capture_video_format *)mineNativeFormat { return &_native; }
- (AVMediaType)mediaType { return AVMediaTypeVideo; }
- (CMFormatDescriptionRef)formatDescription { return _description; }
- (NSArray *)videoSupportedFrameRateRanges { return [[_rates copy] autorelease]; }
- (void)dealloc { [_identifier release];[_rates release];if (_description) CFRelease(_description);[super dealloc]; }
@end

typedef struct { NSMutableArray *devices;int kind; } FoundDevices;
typedef struct { NSMutableArray *formats;NSString *identifier; } FoundFormats;
static void foundFormat(void *opaque,const mine_capture_video_format *format) {
    FoundFormats *context=opaque;
    for (AVCaptureDeviceFormat *existing in context->formats) {
        const mine_capture_video_format *old=existing.mineNativeFormat;
        if (old->width==format->width && old->height==format->height && old->native_format==format->native_format) {
            [existing mineAddFrameRate:format];return;
        }
    }
    AVCaptureDeviceFormat *value=[[AVCaptureDeviceFormat alloc] mineInitWithIdentifier:context->identifier format:format];
    if (value) { [context->formats addObject:value];[value release]; }
}
@interface AVCaptureDevice ()
- (instancetype)mineInitWithIdentifier:(NSString *)identifier name:(NSString *)name kind:(int)kind;
@end
static void foundDevice(void *opaque,const char *identifier,const char *name) {
    FoundDevices *context=opaque;NSString *key=[NSString stringWithUTF8String:identifier];
    if (!key) return;
    AVCaptureDevice *device=[[AVCaptureDevice alloc] mineInitWithIdentifier:key
        name:[NSString stringWithUTF8String:name]?:key kind:context->kind];
    [context->devices addObject:device];[device release];
}
static int kindForType(AVMediaType type) {
    if ([type isEqualToString:AVMediaTypeVideo]) return MINE_CAPTURE_VIDEO;
    if ([type isEqualToString:AVMediaTypeAudio]) return MINE_CAPTURE_AUDIO;
    return 0;
}
@implementation AVCaptureDevice {
    NSString *_identifier,*_name;
    int _kind;
    NSArray *_formats;
    void *_configuration;
    NSThread *_configurationThread;
    NSUInteger _configurationDepth;
}
- (instancetype)mineInitWithIdentifier:(NSString *)identifier name:(NSString *)name kind:(int)kind {
    if ((self=[super init])) { _identifier=[identifier copy];_name=[name copy];_kind=kind; }
    return self;
}
+ (NSArray *)devicesWithMediaType:(AVMediaType)type {
    int kind=kindForType(type);if (!kind) return [NSArray array];
    FoundDevices context={[NSMutableArray array],kind};mine_capture_devices(kind,foundDevice,&context);
    return [[context.devices copy] autorelease];
}
+ (NSArray *)devices { return [[self devicesWithMediaType:AVMediaTypeVideo] arrayByAddingObjectsFromArray:[self devicesWithMediaType:AVMediaTypeAudio]]; }
+ (AVCaptureDevice *)defaultDeviceWithMediaType:(AVMediaType)type { return [[self devicesWithMediaType:type] firstObject]; }
+ (AVCaptureDevice *)defaultDeviceWithDeviceType:(AVCaptureDeviceType)deviceType
    mediaType:(AVMediaType)mediaType position:(AVCaptureDevicePosition)position {
    if (!deviceType) return nil;
    return [AVCaptureDeviceDiscoverySession discoverySessionWithDeviceTypes:@[deviceType]
        mediaType:mediaType position:position].devices.firstObject;
}
+ (AVCaptureDevice *)deviceWithUniqueID:(NSString *)identifier {
    if (!identifier.length) return nil;
    for (AVCaptureDevice *device in [self devices]) if ([device.uniqueID isEqualToString:identifier]) return device;
    return nil;
}
+ (AVAuthorizationStatus)authorizationStatusForMediaType:(AVMediaType)type {
    int kind=kindForType(type);
    if (!kind) [NSException raise:NSInvalidArgumentException format:@"Unsupported capture media type: %@",type];
    return mine_host_capture_authorization(kind)==MINE_CAPTURE_OK?AVAuthorizationStatusAuthorized:AVAuthorizationStatusDenied;
}
+ (void)requestAccessForMediaType:(AVMediaType)type completionHandler:(void (^)(BOOL))handler {
    BOOL allowed=[self authorizationStatusForMediaType:type]==AVAuthorizationStatusAuthorized;
    if (handler) dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT,0),^{handler(allowed);});
}
- (NSString *)uniqueID { return _identifier; }
- (NSString *)modelID { return nil; } // No physical model is supplied by this backend.
- (BOOL)isInUseByAnotherApplication {
    if (_kind==MINE_CAPTURE_AUDIO) return NO; // Pulse sources support shared capture.
    void *native=NULL;mine_capture_video_format format={0};
    int status=mine_host_capture_video_open(_identifier.UTF8String,&native,&format);
    if (native) mine_host_capture_video_close(native);
    return status==MINE_CAPTURE_BUSY;
}
- (NSString *)localizedName { return _name; }
- (int)mineCaptureKind { return _kind; }
- (BOOL)hasMediaType:(AVMediaType)type { return _kind==kindForType(type); }
- (AVCaptureDeviceType)deviceType {
    if (_kind == MINE_CAPTURE_AUDIO) return AVCaptureDeviceTypeMicrophone;
    // V4L2 enumeration supplies no built-in camera topology.
    return AVCaptureDeviceTypeExternal;
}
- (AVCaptureDevicePosition)position { return AVCaptureDevicePositionUnspecified; }
- (BOOL)isConnected {
    for (AVCaptureDevice *device in [[self class] devicesWithMediaType:_kind==MINE_CAPTURE_VIDEO?AVMediaTypeVideo:AVMediaTypeAudio])
        if ([device.uniqueID isEqualToString:_identifier]) return YES;
    return NO;
}
- (NSArray *)formats {
    @synchronized(self) {
        if (_kind!=MINE_CAPTURE_VIDEO) return @[];
        if (!_formats) {
            FoundFormats context={[NSMutableArray array],_identifier};
            if (mine_host_capture_video_formats(_identifier.UTF8String,foundFormat,&context)) return @[];
            _formats=[context.formats copy];
        }
        return [[_formats retain] autorelease];
    }
}
- (int32_t)mineReadCurrent:(mine_capture_video_format *)format {
    @synchronized(self) {
        if (_configuration) return mine_host_capture_video_current(_configuration,format);
        void *handle=NULL;int32_t status=mine_host_capture_video_open(_identifier.UTF8String,&handle,format);
        if (handle) mine_host_capture_video_close(handle);return status;
    }
}
- (AVCaptureDeviceFormat *)activeFormat {
    if (_kind!=MINE_CAPTURE_VIDEO) return nil;
    mine_capture_video_format actual={0};if ([self mineReadCurrent:&actual]) return nil;
    for (AVCaptureDeviceFormat *format in self.formats) {
        const mine_capture_video_format *item=format.mineNativeFormat;
        if (item->width==actual.width && item->height==actual.height && item->native_format==actual.native_format && item->pixel_format==actual.pixel_format) return format;
    }
    return [[[AVCaptureDeviceFormat alloc] mineInitWithIdentifier:_identifier format:&actual] autorelease];
}
- (void)mineRequireConfiguration {
    if (!_configuration || _configurationThread!=[NSThread currentThread])
        [NSException raise:NSGenericException format:@"The current thread must lock %@ for configuration.",_identifier];
}
- (void)setActiveFormat:(AVCaptureDeviceFormat *)format {
    @synchronized(self) {
        [self mineRequireConfiguration];
        if (![format isKindOfClass:AVCaptureDeviceFormat.class] || ![format.mineDeviceIdentifier isEqualToString:_identifier])
            [NSException raise:NSInvalidArgumentException format:@"The format does not belong to %@.",_identifier];
        int32_t status=mine_host_capture_video_set_format(_configuration,format.mineNativeFormat);
        if (status) [NSException raise:NSInvalidArgumentException format:@"%@",MineCaptureError(status,self,@"Set active capture format").localizedDescription];
    }
}
- (CMTime)activeVideoMinFrameDuration { mine_capture_video_format f={0};return [self mineReadCurrent:&f]?kCMTimeInvalid:duration(f.min_duration_numerator,f.min_duration_denominator); }
- (CMTime)activeVideoMaxFrameDuration { mine_capture_video_format f={0};return [self mineReadCurrent:&f]?kCMTimeInvalid:duration(f.max_duration_numerator,f.max_duration_denominator); }
- (void)mineSetFrameDuration:(CMTime)time {
    @synchronized(self) {
        [self mineRequireConfiguration];
        if (!(time.flags&1) || (time.flags&(4|8|16)) || time.epoch || time.value<=0 || time.value>UINT_MAX || time.timescale<=0)
            [NSException raise:NSInvalidArgumentException format:@"A finite positive capture frame duration is required."];
        int32_t status=mine_host_capture_video_set_duration(_configuration,(uint32_t)time.value,(uint32_t)time.timescale);
        if (status) [NSException raise:NSInvalidArgumentException format:@"%@",MineCaptureError(status,self,@"Set capture frame duration").localizedDescription];
    }
}
- (void)setActiveVideoMinFrameDuration:(CMTime)time { [self mineSetFrameDuration:time]; }
- (void)setActiveVideoMaxFrameDuration:(CMTime)time { [self mineSetFrameDuration:time]; }
- (BOOL)lockForConfiguration:(NSError **)error {
    if (error) *error=nil;
    @synchronized(self) {
        if (_configuration && _configurationThread==[NSThread currentThread]) { ++_configurationDepth;return YES; }
        int32_t status=_configuration?MINE_CAPTURE_BUSY:_kind!=MINE_CAPTURE_VIDEO?MINE_CAPTURE_UNSUPPORTED:
            mine_host_capture_video_lock(_identifier.UTF8String,&_configuration);
        if (status) { if (error) *error=MineCaptureError(status,self,@"Lock capture device");return NO; }
        _configurationThread=[[NSThread currentThread] retain];_configurationDepth=1;return YES;
    }
}
- (void)unlockForConfiguration {
    @synchronized(self) {
        [self mineRequireConfiguration];if (--_configurationDepth) return;
        mine_host_capture_video_close(_configuration);_configuration=NULL;
        [_configurationThread release];_configurationThread=nil;
    }
}
- (void)dealloc {
    if (_configuration) mine_host_capture_video_close(_configuration);
    [_configurationThread release];[_formats release];[_identifier release];[_name release];[super dealloc];
}
@end

@implementation AVCaptureDeviceDiscoverySession {
    NSArray<AVCaptureDeviceType> *_deviceTypes;
    AVMediaType _mediaType;
    AVCaptureDevicePosition _position;
}

+ (instancetype)discoverySessionWithDeviceTypes:(NSArray<AVCaptureDeviceType> *)deviceTypes
    mediaType:(AVMediaType)mediaType position:(AVCaptureDevicePosition)position {
    if (![deviceTypes isKindOfClass:NSArray.class] || !deviceTypes.count ||
        (mediaType && ![mediaType isKindOfClass:NSString.class]) ||
        position < AVCaptureDevicePositionUnspecified || position > AVCaptureDevicePositionFront)
        MineAVCaptureRaise(NSInvalidArgumentException, @"Invalid capture-device discovery criteria.");
    for (id type in deviceTypes)
        if (![type isKindOfClass:NSString.class] || ![type length])
            MineAVCaptureRaise(NSInvalidArgumentException, @"A capture device type must be a nonempty string.");
    AVCaptureDeviceDiscoverySession *discovery = [[[self alloc] init] autorelease];
    discovery->_deviceTypes = [deviceTypes copy];
    discovery->_mediaType = [mediaType copy];
    discovery->_position = position;
    return discovery;
}

- (NSArray<AVCaptureDevice *> *)devices {
    NSArray<AVCaptureDevice *> *devices = _mediaType ? [AVCaptureDevice devicesWithMediaType:_mediaType]
                                                   : [AVCaptureDevice devices];
    NSMutableArray *matches = [NSMutableArray array];
    for (AVCaptureDevice *device in devices) {
        if (_position != AVCaptureDevicePositionUnspecified && device.position != _position) continue;
        AVCaptureDeviceType type = device.deviceType;
        if ([_deviceTypes containsObject:type] ||
            ([type isEqualToString:AVCaptureDeviceTypeExternal] &&
             [_deviceTypes containsObject:AVCaptureDeviceTypeExternalUnknown]) ||
            ([type isEqualToString:AVCaptureDeviceTypeMicrophone] &&
             [_deviceTypes containsObject:AVCaptureDeviceTypeBuiltInMicrophone]))
            [matches addObject:device];
    }
    return [[matches copy] autorelease];
}

- (void)dealloc {
    [_deviceTypes release];
    [_mediaType release];
    [super dealloc];
}
@end
