/* SPDX-License-Identifier: MIT */
#import <CoreMediaIO/CoreMediaIO.h>
#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>
#include <mine/capture_abi.h>
#include <limits.h>
#include <string.h>

@interface MineCMIORegistry : NSObject
+ (void)pollDevices:(NSTimer *)timer;
@end
@interface MineCMIOListener : NSObject {
@public
    CMIOObjectID object;
    CMIOObjectPropertyAddress address;
    CMIOObjectPropertyListenerProc callback;
    void *context;
    id snapshot;
    BOOL active;
}
@end
@implementation MineCMIOListener
- (void)dealloc { [snapshot release]; [super dealloc]; }
@end

@interface MineCMIOStream : NSObject {
@public
    CMIOStreamID streamID;
    CMIODeviceID deviceID;
    NSString *node;
    CMSimpleQueueRef queue;
    CMIODeviceStreamQueueAlteredProc callback;
    void *context;
@private
    NSCondition *_state;
    NSThread *_deliveryThread;
    void *_lease;
    BOOL _stopping;
    mine_capture_video_format _format;
}
- (BOOL)readFormat:(mine_capture_video_format *)format;
- (BOOL)isRunning;
- (OSStatus)start;
- (void)stop;
@end

static OSStatus streamStatus(int status) {
    switch (status) {
    case MINE_CAPTURE_OK: return kCMIOHardwareNoError;
    case MINE_CAPTURE_DISCONNECTED: return kCMIOHardwareBadDeviceError;
    case MINE_CAPTURE_UNSUPPORTED: return kCMIOHardwareUnsupportedOperationError;
    default: return kCMIOHardwareIllegalOperationError;
    }
}

@implementation MineCMIOStream
- (instancetype)init {
    if ((self = [super init])) {
        _state = [NSCondition new];
        if (CMSimpleQueueCreate(NULL, 4, &queue)) { [self release]; return nil; }
    }
    return self;
}
- (BOOL)readFormat:(mine_capture_video_format *)format {
    [_state lock];
    BOOL open = _lease != NULL;
    if (open) *format = _format;
    [_state unlock];
    return open || mine_host_capture_video_stream_probe(node.UTF8String, format) == MINE_CAPTURE_OK;
}
- (BOOL)isRunning {
    [_state lock];
    BOOL running = _lease && !_stopping;
    [_state unlock];
    return running;
}
- (void)deliver:(void *)lease format:(mine_capture_video_format)format {
    [_state lock];
    _deliveryThread = [NSThread.currentThread retain];
    [_state unlock];
    CMVideoFormatDescriptionRef description = NULL;
    CVPixelBufferRef image = NULL;
    CMTime duration = format.min_duration_numerator && format.min_duration_denominator &&
        format.min_duration_denominator <= INT32_MAX ?
        CMTimeMake(format.min_duration_numerator, format.min_duration_denominator) : kCMTimeInvalid;
    int64_t lastPTS = 0;
    @try {
        if (CMVideoFormatDescriptionCreate(NULL, format.pixel_format, format.width, format.height,
                                           NULL, &description)) return;
        while ([self isRunning]) @autoreleasepool {
            int64_t pts = 0;
            if (CMSimpleQueueGetCount(queue) == CMSimpleQueueGetCapacity(queue)) {
                int status = mine_host_capture_video_stream_read(lease, NULL, 0, 0, &pts);
                if (status && status != MINE_CAPTURE_TIMEOUT) break;
                continue;
            }
            if (!image && CVPixelBufferCreate(NULL, format.width, format.height, format.pixel_format, NULL, &image)) break;
            if (CVPixelBufferLockBaseAddress(image, 0)) break;
            int status = mine_host_capture_video_stream_read(lease, CVPixelBufferGetBaseAddress(image),
                (uint32_t)CVPixelBufferGetBytesPerRow(image), CVPixelBufferGetDataSize(image), &pts);
            CVPixelBufferUnlockBaseAddress(image, 0);
            CMSampleBufferRef sample = NULL;
            if (!status && pts > lastPTS && [self isRunning]) {
                CMSampleTimingInfo timing = {duration, CMTimeMake(pts, 1000000000), kCMTimeInvalid};
                if (CMSampleBufferCreateReadyWithImageBuffer(NULL, image, description, &timing, &sample))
                    status = MINE_CAPTURE_MEMORY;
            }
            if (status && status != MINE_CAPTURE_TIMEOUT) break;
            if (!sample) continue;
            CVPixelBufferRelease(image);
            image = NULL;
            lastPTS = pts;
            @try {
                @synchronized (self) {
                    // A dequeuer owns one reference; keep the callback token
                    // alive even if another thread dequeues and releases it.
                    CFRetain(sample);
                    if (CMSimpleQueueEnqueue(queue, sample)) CFRelease(sample);
                    else if (callback) callback(streamID, (void *)sample, context);
                }
            } @finally { CFRelease(sample); }
        }
    } @finally {
        if (image) CVPixelBufferRelease(image);
        if (description) CFRelease(description);
        mine_host_capture_video_stream_close(lease);
        [_state lock];
        _lease = NULL;
        [_deliveryThread release];
        _deliveryThread = nil;
        [_state broadcast];
        [_state unlock];
    }
}
- (OSStatus)start {
    [_state lock];
    if (_lease) {
        OSStatus result = _stopping ? kCMIOHardwareIllegalOperationError : kCMIOHardwareNoError;
        [_state unlock];
        return result;
    }
    int status = mine_host_capture_video_stream_start(node.UTF8String, &_lease, &_format);
    if (!status) {
        _stopping = NO;
        void *lease = _lease;
        mine_capture_video_format format = _format;
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
            [self deliver:lease format:format];
        });
    }
    [_state unlock];
    return streamStatus(status);
}
- (void)stop {
    [_state lock];
    _stopping = YES;
    if (NSThread.currentThread != _deliveryThread)
        while (_lease) [_state wait];
    [_state unlock];
}
- (void)dealloc {
    if (queue) {
        const void *sample;
        while ((sample = CMSimpleQueueDequeue(queue))) CFRelease(sample);
        CFRelease(queue);
    }
    [node release];
    [_state release];
    [super dealloc];
}
@end

// AVCaptureDevice is already backed by the host V4L2 capability query. A camera
// keeps its object ID for a node path within this process, independently of order.
static NSMutableDictionary *idsForNode;
static NSMutableDictionary *streamsForDevices, *streamsForIDs;
static CMIODeviceID nextID = kCMIOObjectSystemObject + 1;
static NSMutableArray *listeners;
static NSTimer *monitor;

static NSDictionary *cameraSnapshot(void) {
    NSArray *cameras = [AVCaptureDevice devicesWithMediaType:AVMediaTypeVideo];
    NSMutableDictionary *devices = [NSMutableDictionary dictionary];
    @synchronized(MineCMIORegistry.class) {
        if (!idsForNode) idsForNode = [NSMutableDictionary new];
        for (AVCaptureDevice *camera in cameras) {
            NSString *uid = camera.uniqueID;
            if (!uid.length) continue;
            NSNumber *key = idsForNode[uid];
            if (!key) {
                key = @(nextID++);
                idsForNode[uid] = key;
            }
            devices[key] = camera;
        }
    }
    return devices;
}

static NSArray *sortedIDs(NSDictionary *devices) {
    return [devices.allKeys sortedArrayUsingSelector:@selector(compare:)];
}

static MineCMIOStream *deviceStream(CMIODeviceID device, AVCaptureDevice *camera) {
    if (!camera) return nil;
    MineCMIOStream *stream;
    @synchronized (MineCMIORegistry.class) { stream = streamsForDevices[@(device)]; }
    mine_capture_video_format format;
    if (stream) return [stream readFormat:&format] ? stream : nil;
    if (mine_host_capture_video_stream_probe(camera.uniqueID.UTF8String, &format)) return nil;
    @synchronized (MineCMIORegistry.class) {
        if (!streamsForDevices) {
            streamsForDevices = [NSMutableDictionary new];
            streamsForIDs = [NSMutableDictionary new];
        }
        stream = streamsForDevices[@(device)];
        if (!stream && (stream = [[MineCMIOStream new] autorelease])) {
            stream->streamID = nextID++;
            stream->deviceID = device;
            stream->node = [camera.uniqueID copy];
            streamsForDevices[@(device)] = stream;
            streamsForIDs[@(stream->streamID)] = stream;
        }
    }
    return stream;
}

static MineCMIOStream *streamByID(CMIOStreamID streamID) {
    @synchronized (MineCMIORegistry.class) { return streamsForIDs[@(streamID)]; }
}

static OSStatus streamProperty(MineCMIOStream *stream, const CMIOObjectPropertyAddress *addr, id *out) {
    if (addr->mElement != kCMIOObjectPropertyElementMain || addr->mScope != kCMIOObjectPropertyScopeGlobal)
        return kCMIOHardwareUnknownPropertyError;
    const CMIOObjectPropertySelector selector = addr->mSelector;
    switch (selector) {
    case kCMIOObjectPropertyClass: *out = @(kCMIOStreamClassID); return 0;
    case kCMIOObjectPropertyOwner: *out = @(stream->deviceID); return 0;
    case kCMIOObjectPropertyOwnedObjects: *out = @[]; return 0;
    case kCMIOStreamPropertyDirection: *out = @1; return 0;
    case kCMIOStreamPropertyFormatDescription:
    case kCMIOStreamPropertyFrameRate: {
        mine_capture_video_format format;
        if (![stream readFormat:&format]) return kCMIOHardwareBadStreamError;
        if (selector == kCMIOStreamPropertyFrameRate) {
            if (!format.min_duration_numerator || !format.min_duration_denominator)
                return kCMIOHardwareUnknownPropertyError;
            *out = @((double)format.min_duration_denominator / format.min_duration_numerator);
            return 0;
        }
        CMVideoFormatDescriptionRef description = NULL;
        if (CMVideoFormatDescriptionCreate(NULL, format.pixel_format, format.width, format.height, NULL,
                                           &description)) return kCMIOHardwareIllegalOperationError;
        *out = [(id)description autorelease];
        return 0;
    }
    }
    return kCMIOHardwareUnknownPropertyError;
}

static OSStatus propertyValue(CMIOObjectID object, const CMIOObjectPropertyAddress *addr,
                              NSDictionary *devices, id *out) {
    if (!addr) return kCMIOHardwareIllegalOperationError;
    BOOL system = object == kCMIOObjectSystemObject;
    AVCaptureDevice *camera = devices[@(object)];
    MineCMIOStream *stream = streamByID(object);
    if (stream && devices[@(stream->deviceID)]) return streamProperty(stream, addr, out);
    if (!system && !camera) return kCMIOHardwareBadObjectError;
    if (addr->mElement != kCMIOObjectPropertyElementMain) return kCMIOHardwareUnknownPropertyError;
    CMIOObjectPropertySelector selector = addr->mSelector;
    if (addr->mScope != kCMIOObjectPropertyScopeGlobal &&
        !(!system && selector == kCMIODevicePropertyStreams &&
          (addr->mScope == kCMIODevicePropertyScopeInput || addr->mScope == kCMIODevicePropertyScopeOutput)))
        return kCMIOHardwareUnknownPropertyError;
    switch (selector) {
    case kCMIOObjectPropertyClass:
        *out = @(system ? kCMIOSystemObjectClassID : kCMIODeviceClassID); return 0;
    case kCMIOObjectPropertyOwner:
        *out = @(system ? kCMIOObjectUnknown : kCMIOObjectSystemObject); return 0;
    case kCMIOObjectPropertyOwnedObjects:
        if (system) *out = sortedIDs(devices);
        else {
            MineCMIOStream *input = deviceStream(object, camera);
            *out = input ? @[@(input->streamID)] : @[];
        }
        return 0;
    }
    if (system) {
        switch (selector) {
        case kCMIOHardwarePropertyDevices: *out = sortedIDs(devices); return 0;
        case kCMIOHardwarePropertyDefaultInputDevice:
            *out = sortedIDs(devices).firstObject ?: @(kCMIOObjectUnknown); return 0;
        case kCMIOHardwarePropertyDefaultOutputDevice: *out = @(kCMIOObjectUnknown); return 0;
        }
    } else {
        switch (selector) {
        case kCMIOObjectPropertyName: *out = camera.localizedName ?: camera.uniqueID; return 0;
        case kCMIODevicePropertyDeviceUID: *out = camera.uniqueID; return 0;
        case kCMIODevicePropertyDeviceIsAlive: *out = @1; return 0;
        case kCMIODevicePropertyDeviceIsRunning: {
            @synchronized (MineCMIORegistry.class) { stream = streamsForDevices[@(object)]; }
            *out = @([stream isRunning] ? 1 : 0); return 0;
        }
        case kCMIODevicePropertyStreams: {
            MineCMIOStream *input = addr->mScope == kCMIODevicePropertyScopeOutput ? nil : deviceStream(object, camera);
            *out = input ? @[@(input->streamID)] : @[];
            return 0;
        }
        }
    }
    return kCMIOHardwareUnknownPropertyError;
}

static UInt32 valueSize(id value, CMIOObjectPropertySelector selector) {
    if ([value isKindOfClass:NSArray.class]) return (UInt32)([value count] * sizeof(CMIODeviceID));
    if ([value isKindOfClass:NSString.class]) return sizeof(CFStringRef);
    if (selector == kCMIOStreamPropertyFormatDescription) return sizeof(CMFormatDescriptionRef);
    if (selector == kCMIOStreamPropertyFrameRate) return sizeof(double);
    return sizeof(UInt32);
}

Boolean CMIOObjectHasProperty(CMIOObjectID object, const CMIOObjectPropertyAddress *address) {
    @autoreleasepool {
        id value;
        return propertyValue(object, address, cameraSnapshot(), &value) == 0;
    }
}

OSStatus CMIOObjectIsPropertySettable(CMIOObjectID object, const CMIOObjectPropertyAddress *address, Boolean *out) {
    if (!out) return kCMIOHardwareIllegalOperationError;
    @autoreleasepool {
        id value;
        OSStatus result = propertyValue(object, address, cameraSnapshot(), &value);
        if (!result) *out = 0;
        return result;
    }
}

OSStatus CMIOObjectGetPropertyDataSize(CMIOObjectID object, const CMIOObjectPropertyAddress *address,
    UInt32 qualifierSize, const void *qualifier, UInt32 *out) {
    if (!out) return kCMIOHardwareIllegalOperationError;
    if (qualifierSize || qualifier) return kCMIOHardwareBadPropertySizeError;
    @autoreleasepool {
        id value;
        OSStatus result = propertyValue(object, address, cameraSnapshot(), &value);
        if (!result) *out = valueSize(value, address->mSelector);
        return result;
    }
}

OSStatus CMIOObjectGetPropertyData(CMIOObjectID object, const CMIOObjectPropertyAddress *address,
    UInt32 qualifierSize, const void *qualifier, UInt32 capacity, UInt32 *out, void *data) {
    if (qualifierSize || qualifier) return kCMIOHardwareBadPropertySizeError;
    @autoreleasepool {
        id value;
        OSStatus result = propertyValue(object, address, cameraSnapshot(), &value);
        if (result) return result;
        UInt32 size = valueSize(value, address->mSelector);
        if (capacity < size || (size && !data)) return kCMIOHardwareBadPropertySizeError;
        if ([value isKindOfClass:NSArray.class]) {
            char *destination = data;
            for (NSNumber *number in value) {
                CMIODeviceID identifier = number.unsignedIntValue;
                memcpy(destination, &identifier, sizeof(identifier));
                destination += sizeof(identifier);
            }
        } else if ([value isKindOfClass:NSString.class] ||
                   address->mSelector == kCMIOStreamPropertyFormatDescription) {
            CFTypeRef object = CFRetain((CFTypeRef)value);
            memcpy(data, &object, sizeof(object));
        } else if (address->mSelector == kCMIOStreamPropertyFrameRate) {
            double scalar = [value doubleValue];
            memcpy(data, &scalar, sizeof(scalar));
        } else {
            UInt32 scalar = [value unsignedIntValue];
            memcpy(data, &scalar, sizeof(scalar));
        }
        if (out) *out = size;
        return 0;
    }
}

OSStatus CMIOObjectSetPropertyData(CMIOObjectID object, const CMIOObjectPropertyAddress *address,
    UInt32 qualifierSize, const void *qualifier, UInt32 size, const void *data) {
    (void)size; (void)data;
    if (qualifierSize || qualifier) return kCMIOHardwareBadPropertySizeError;
    @autoreleasepool {
        id value;
        OSStatus result = propertyValue(object, address, cameraSnapshot(), &value);
        return result ?: kCMIOHardwareUnsupportedOperationError;
    }
}

static MineCMIOListener *findListener(CMIOObjectID object, const CMIOObjectPropertyAddress *address,
                                     CMIOObjectPropertyListenerProc callback, void *context) {
    for (MineCMIOListener *entry in listeners)
        if (entry->object == object && entry->callback == callback && entry->context == context &&
            !memcmp(&entry->address, address, sizeof(*address))) return entry;
    return nil;
}

@implementation MineCMIORegistry
+ (void)pollDevices:(NSTimer *)timer {
    NSArray *batch;
    @synchronized(self) {
        if (monitor != timer) return;
        batch = [[listeners copy] autorelease];
    }
    NSDictionary *devices = cameraSnapshot();
    for (MineCMIOListener *entry in batch) {
        id value;
        if (propertyValue(entry->object, &entry->address, devices, &value)) value = [NSNull null];
        @synchronized (entry) {
            if (!entry->active || [value isEqual:entry->snapshot]) continue;
            [entry->snapshot release];
            entry->snapshot = [value retain];
            entry->callback(entry->object, 1, &entry->address, entry->context);
        }
    }
}
@end

OSStatus CMIOObjectAddPropertyListener(CMIOObjectID object, const CMIOObjectPropertyAddress *address,
                                      CMIOObjectPropertyListenerProc callback, void *context) {
    if (!address || !callback) return kCMIOHardwareIllegalOperationError;
    @autoreleasepool {
        id value;
        OSStatus result = propertyValue(object, address, cameraSnapshot(), &value);
        if (result) return result;
        @synchronized(MineCMIORegistry.class) {
            if (findListener(object, address, callback, context)) return 0;
            if (!listeners) listeners = [NSMutableArray new];
            MineCMIOListener *entry = [MineCMIOListener new];
            entry->object = object;
            entry->address = *address;
            entry->callback = callback;
            entry->context = context;
            entry->snapshot = [value retain];
            entry->active = YES;
            [listeners addObject:entry];
            [entry release];
            if (!monitor) {
                monitor = [[NSTimer timerWithTimeInterval:.5 target:MineCMIORegistry.class
                    selector:@selector(pollDevices:) userInfo:nil repeats:YES] retain];
                [NSRunLoop.mainRunLoop addTimer:monitor forMode:NSRunLoopCommonModes];
            }
        }
    }
    return 0;
}

OSStatus CMIOObjectRemovePropertyListener(CMIOObjectID object, const CMIOObjectPropertyAddress *address,
                                         CMIOObjectPropertyListenerProc callback, void *context) {
    if (!address || !callback) return kCMIOHardwareIllegalOperationError;
    MineCMIOListener *entry;
    @synchronized(MineCMIORegistry.class) {
        entry = [findListener(object, address, callback, context) retain];
        if (!entry) return kCMIOHardwareIllegalOperationError;
        [listeners removeObject:entry];
        if (!listeners.count) {
            [monitor invalidate];
            [monitor release];
            monitor = nil;
        }
    }
    @synchronized (entry) { entry->active = NO; }
    [entry release];
    return 0;
}

OSStatus CMIODeviceStartStream(CMIODeviceID device, CMIOStreamID stream) {
    @autoreleasepool {
        if (!cameraSnapshot()[@(device)]) return kCMIOHardwareBadDeviceError;
        MineCMIOStream *input = streamByID(stream);
        return input && input->deviceID == device ? [input start] : kCMIOHardwareBadStreamError;
    }
}

OSStatus CMIODeviceStopStream(CMIODeviceID device, CMIOStreamID stream) {
    @autoreleasepool {
        MineCMIOStream *input = streamByID(stream);
        if (!input || input->deviceID != device)
            return cameraSnapshot()[@(device)] ? kCMIOHardwareBadStreamError : kCMIOHardwareBadDeviceError;
        [input stop];
        return 0;
    }
}

OSStatus CMIOStreamCopyBufferQueue(CMIOStreamID stream, CMIODeviceStreamQueueAlteredProc callback,
    void *context, CMSimpleQueueRef *queue) {
    if (!queue) return kCMIOHardwareIllegalOperationError;
    *queue = NULL;
    @autoreleasepool {
        MineCMIOStream *input = streamByID(stream);
        if (!input) return kCMIOHardwareBadStreamError;
        @synchronized (input) {
            input->callback = callback;
            input->context = context;
            *queue = (CMSimpleQueueRef)CFRetain(input->queue);
        }
        return 0;
    }
}

OSStatus CMIOStreamDeckPlay(CMIOStreamID stream) {
    (void)stream;
    return kCMIOHardwareBadStreamError;
}

OSStatus CMIOStreamDeckStop(CMIOStreamID stream) { return CMIOStreamDeckPlay(stream); }

OSStatus CMIOStreamDeckJog(CMIOStreamID stream, SInt32 speed) {
    (void)speed;
    return CMIOStreamDeckPlay(stream);
}

OSStatus CMIOStreamDeckCueTo(CMIOStreamID stream, double frame, Boolean playOnCue) {
    (void)frame; (void)playOnCue;
    return CMIOStreamDeckPlay(stream);
}
