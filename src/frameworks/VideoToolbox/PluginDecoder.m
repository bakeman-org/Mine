/* SPDX-License-Identifier: MIT */
#import "PluginDecoder.h"
#import "CodecRegistry.h"

/* Intel components use legacy four-byte packing. ARM64 uses native pointer
 * alignment. Version two adds format acceptance after the optional callbacks. */
#if defined(__x86_64__) || defined(__i386__)
#pragma pack(push, 4)
#endif
typedef struct {
    uint32_t version;
    OSStatus (*start)(CMBaseObjectRef, void *, CMVideoFormatDescriptionRef);
    OSStatus (*decode)(CMBaseObjectRef, void *, CMSampleBufferRef, VTDecodeFrameFlags, VTDecodeInfoFlags *);
    void *reserved[3];
    Boolean (*canAccept)(CMBaseObjectRef, CMFormatDescriptionRef);
    OSStatus (*finishDelayedFrames)(CMBaseObjectRef);
} MineVTDecoderClass;
#if defined(__x86_64__) || defined(__i386__)
#pragma pack(pop)
#endif

@interface MineVTPluginFrame : NSObject {
@public
    void *refcon;
    CMTime pts, duration;
    BOOL finished, suppressImage;
}
@end
@implementation MineVTPluginFrame
@end

@implementation MineVTPluginDecoder {
    CMBaseObjectRef _component;
    const CMBaseVTable *_vtable;
    const MineVTDecoderClass *_methods;
    CMVideoFormatDescriptionRef _format;
    NSDictionary *_attributes;
    CVPixelBufferPoolRef _pool;
    VTDecompressionOutputCallbackRecord _callback;
    NSCondition *_state;
    NSRecursiveLock *_calls;
    NSMutableDictionary *_pending;
    NSUInteger _delivering;
    BOOL _invalid;
}
- (instancetype)initWithComponent:(CMBaseObjectRef)component format:(CMVideoFormatDescriptionRef)format
                       attributes:(NSDictionary *)attributes callback:(const VTDecompressionOutputCallbackRecord *)callback {
    if ((self = [super init])) {
        _component = (CMBaseObjectRef)CFRetain(component);
        _vtable = CMBaseObjectGetVTable(component);
        _methods = _vtable->derivedClass;
        _format = (CMVideoFormatDescriptionRef)CFRetain(format);
        _attributes = [attributes copy];
        _callback = *callback;
        _calls = [NSRecursiveLock new];
        _state = [NSCondition new];
        _pending = [NSMutableDictionary new];
    }
    return self;
}
- (OSStatus)start {
    if (!_methods || !_methods->start || !_methods->decode)
        return kVTVideoDecoderUnsupportedDataFormatErr;
    return _methods->start(_component, self, _format);
}
- (void)dealloc {
    [self invalidate];
    CFRelease(_component); CFRelease(_format); CFRelease(_pool);
    [_attributes release]; [_pending release]; [_state release]; [_calls release];
    [super dealloc];
}
- (BOOL)accepts:(CMFormatDescriptionRef)format {
    if (!format || CMFormatDescriptionGetMediaSubType(format) != CMFormatDescriptionGetMediaSubType(_format))
        return NO;
    [_calls lock];
    BOOL accepted = NO;
    if (!_invalid) {
        if (format == _format) accepted = YES;
        else if (_methods->version >= 2 && _methods->canAccept)
            accepted = _methods->canAccept(_component, format);
        else {
            CMVideoDimensions a = CMVideoFormatDescriptionGetDimensions(_format);
            CMVideoDimensions b = CMVideoFormatDescriptionGetDimensions(format);
            CFDictionaryRef x = CMFormatDescriptionGetExtensions(_format), y = CMFormatDescriptionGetExtensions(format);
            accepted = a.width == b.width && a.height == b.height && (x == y || (x && y && CFEqual(x, y)));
        }
    }
    [_calls unlock];
    return accepted;
}
- (OSStatus)decode:(CMSampleBufferRef)sample flags:(VTDecodeFrameFlags)flags
            refcon:(void *)refcon info:(VTDecodeInfoFlags *)info {
    if (info) *info = 0;
    if (!sample || (flags & ~MineVTDecodeFlags))
        return kVTParameterErr;
    [self retain];
    [_calls lock];
    if (_invalid || ![self accepts:CMSampleBufferGetFormatDescription(sample)]) {
        OSStatus error = _invalid ? kVTInvalidSessionErr : kVTVideoDecoderUnsupportedDataFormatErr;
        [_calls unlock]; [self release];
        return error;
    }
    MineVTPluginFrame *frame = [MineVTPluginFrame new];
    frame->refcon = refcon; frame->pts = CMSampleBufferGetPresentationTimeStamp(sample);
    frame->duration = CMSampleBufferGetDuration(sample);
    frame->suppressImage = (flags & kVTDecodeFrame_DoNotOutputFrame) != 0;
    NSValue *key = [NSValue valueWithPointer:frame];
    [_state lock]; _pending[key] = frame; [_state unlock];

    VTDecodeInfoFlags emitted = 0;
    OSStatus status = _methods->decode(_component, frame, sample, flags, &emitted);
    [_calls unlock];
    if (!status && (emitted & kVTDecodeInfo_FrameDropped))
        [self emit:frame status:0 flags:emitted image:NULL];
    [_state lock];
    if (status) { [_pending removeObjectForKey:key]; frame->finished = YES; [_state broadcast]; }
    else if (!(flags & (kVTDecodeFrame_EnableAsynchronousDecompression | kVTDecodeFrame_EnableTemporalProcessing))) {
        while (!frame->finished && !_invalid) [_state wait];
        if (_invalid && !frame->finished) status = kVTInvalidSessionErr;
    }
    [_state unlock];
    [frame release];
    if (info) *info = emitted;
    [self release];
    return status;
}
- (OSStatus)emit:(void *)token status:(OSStatus)error flags:(VTDecodeInfoFlags)flags image:(CVImageBufferRef)image {
    if (!token) return kVTParameterErr;
    NSValue *key = [NSValue valueWithPointer:token];
    [_state lock];
    MineVTPluginFrame *frame = [_pending[key] retain];
    if (!frame) { OSStatus status = _invalid ? kVTInvalidSessionErr : kVTParameterErr; [_state unlock]; return status; }
    [self retain];
    [_pending removeObjectForKey:key]; _delivering++;
    [_state unlock];
    @try {
        _callback.decompressionOutputCallback(_callback.decompressionOutputRefCon, frame->refcon,
                                             error, flags, frame->suppressImage ? NULL : image,
                                             frame->pts, frame->duration);
    } @finally {
        [_state lock]; frame->finished = YES; _delivering--; [_state broadcast]; [_state unlock];
        [frame release];
        [self release];
    }
    return 0;
}
- (OSStatus)finishDelayedFrames {
    [self retain];
    [_calls lock];
    OSStatus status = _invalid ? kVTInvalidSessionErr : 0;
    if (!status && _methods->version >= 3 && _methods->finishDelayedFrames)
        status = _methods->finishDelayedFrames(_component);
    [_calls unlock];
    [self release];
    return status;
}
- (OSStatus)waitForFrames {
    [self retain];
    [_calls lock];
    [_state lock];
    NSArray *outstanding = [_pending.allValues copy];
    [_state unlock];
    OSStatus status = [self finishDelayedFrames];
    [_calls unlock];
    if (!status) {
        [_state lock];
        for (MineVTPluginFrame *frame in outstanding) {
            while (!_invalid && !frame->finished) [_state wait];
        }
        while (!_invalid && _delivering) [_state wait];
        if (_invalid) status = kVTInvalidSessionErr;
        [_state unlock];
    }
    [outstanding release];
    [self release];
    return status;
}
- (void)invalidate {
    [_calls lock];
    [_state lock];
    if (_invalid) { [_state unlock]; [_calls unlock]; return; }
    _invalid = YES;
    NSArray *abandoned = [_pending.allValues copy];
    [_pending removeAllObjects]; [_state broadcast]; [_state unlock];
    [_calls unlock];
    if (_vtable->baseClass->invalidate) _vtable->baseClass->invalidate(_component);
    for (MineVTPluginFrame *frame in abandoned) {
        _callback.decompressionOutputCallback(_callback.decompressionOutputRefCon, frame->refcon,
                                              kVTInvalidSessionErr, kVTDecodeInfo_FrameDropped,
                                              NULL, frame->pts, frame->duration);
    }
    [abandoned release];
}
- (OSStatus)copyProperty:(CFStringRef)key allocator:(CFAllocatorRef)allocator out:(CFTypeRef *)out {
    [_calls lock];
    OSStatus error = _invalid ? kVTInvalidSessionErr : !_vtable->baseClass->copyProperty ? kVTPropertyNotSupportedErr :
        _vtable->baseClass->copyProperty(_component, key, allocator, out);
    [_calls unlock];
    return error;
}
- (OSStatus)copySupportedProperties:(CFDictionaryRef *)out {
    [_calls lock];
    OSStatus status = _invalid ? kVTInvalidSessionErr : kVTPropertyNotSupportedErr;
    if (!_invalid && _vtable->baseClass->copyProperty)
        status = _vtable->baseClass->copyProperty(_component, CFSTR("SupportedPropertyDictionary"), NULL, out);
    [_calls unlock];
    return status;
}
- (OSStatus)setProperty:(CFStringRef)key value:(CFTypeRef)value {
    [_calls lock];
    OSStatus error = _invalid ? kVTInvalidSessionErr : !_vtable->baseClass->setProperty ? kVTPropertyNotSupportedErr :
        _vtable->baseClass->setProperty(_component, key, value);
    [_calls unlock];
    return error;
}
- (CFDictionaryRef)destinationAttributes { return (CFDictionaryRef)_attributes; }
- (CVPixelBufferPoolRef)pool {
    [_state lock];
    CVPixelBufferPoolRef current = (CVPixelBufferPoolRef)[[(id)_pool retain] autorelease];
    [_state unlock];
    return current;
}
- (OSStatus)setPixelAttributes:(NSDictionary *)requirements {
    if (![requirements isKindOfClass:[NSDictionary class]]) return kVTParameterErr;
    NSMutableDictionary *combined = [[requirements mutableCopy] autorelease];
    if (_attributes) [combined addEntriesFromDictionary:_attributes];
    NSString *formatKey = (id)kCVPixelBufferPixelFormatTypeKey;
    id produced = requirements[formatKey], wanted = _attributes[formatKey];
    NSArray *offered = [produced isKindOfClass:[NSArray class]] ? produced : produced ? @[produced] : nil;
    NSArray *requested = [wanted isKindOfClass:[NSArray class]] ? wanted : wanted ? @[wanted] : nil;
    id selected = nil;
    for (id candidate in (requested ?: offered)) {
        if ([candidate isKindOfClass:[NSNumber class]] && (!offered || [offered containsObject:candidate])) {
            selected = candidate;
            break;
        }
    }
    if (!selected) return kVTVideoDecoderUnsupportedDataFormatErr;
    combined[formatKey] = selected;
    CMVideoDimensions size = CMVideoFormatDescriptionGetDimensions(_format);
    if (!combined[(id)kCVPixelBufferWidthKey]) combined[(id)kCVPixelBufferWidthKey] = @(size.width);
    if (!combined[(id)kCVPixelBufferHeightKey]) combined[(id)kCVPixelBufferHeightKey] = @(size.height);
    CVPixelBufferPoolRef pool = NULL;
    OSStatus error = CVPixelBufferPoolCreate(NULL, NULL, (CFDictionaryRef)combined, &pool);
    if (!error) {
        [_state lock];
        if (_invalid) error = kVTInvalidSessionErr;
        else { CVPixelBufferPoolRef old = _pool; _pool = pool; pool = old; }
        [_state unlock];
    }
    CFRelease(pool);
    return error;
}
@end

static MineVTPluginDecoder *session(void *token) {
    return [(id)token isKindOfClass:[MineVTPluginDecoder class]] ? (MineVTPluginDecoder *)token : nil;
}
CFDictionaryRef VTDecoderSessionGetDestinationPixelBufferAttributes(void *value) {
    return [session(value) destinationAttributes];
}
CVPixelBufferPoolRef VTDecoderSessionGetPixelBufferPool(void *value) { return [session(value) pool]; }
OSStatus VTDecoderSessionSetPixelBufferAttributes(void *value, CFDictionaryRef attrs) {
    MineVTPluginDecoder *s = session(value);
    return s ? [s setPixelAttributes:(NSDictionary *)attrs] : kVTInvalidSessionErr;
}
OSStatus VTDecoderSessionEmitDecodedFrame(void *value, void *frame, OSStatus status, VTDecodeInfoFlags flags,
                                         CVImageBufferRef image) {
    MineVTPluginDecoder *s = session(value);
    return s ? [s emit:frame status:status flags:flags image:image] : kVTInvalidSessionErr;
}

OSStatus MineVTCreatePluginDecoder(CFAllocatorRef allocator, CMVideoFormatDescriptionRef format,
                                 CFDictionaryRef specification, CFDictionaryRef attributes,
                                 const VTDecompressionOutputCallbackRecord *callback,
                                 VTDecompressionSessionRef *out) {
    CMVideoCodecType codec = CMFormatDescriptionGetMediaSubType(format);
    NSDictionary *settings = (NSDictionary *)specification;
    NSString *requested = settings[@"DecoderID"];
    id requireHardware = settings[(id)kVTVideoDecoderSpecification_RequireHardwareAcceleratedVideoDecoder];
    id enableHardware = settings[(id)kVTVideoDecoderSpecification_EnableHardwareAcceleratedVideoDecoder];
    OSStatus result = kVTCouldNotFindVideoDecoderErr;
    for (MineVTCodec *candidate in MineVTCodecs(MineCMVideoDecoderClass, codec)) {
        if (requested && ![requested isEqual:candidate.identity]) continue;
        id hw = candidate.info[@"IsHardwareAccelerated"] ?: candidate.info[@"CMMatchingInfo"][@"IsHardwareAccelerated"];
        if (([requireHardware boolValue] && ![hw boolValue]) || (enableHardware && ![enableHardware boolValue] && [hw boolValue])) continue;
        VTVideoCodecFactory create = candidate.factory;
        if (!create) continue;
        CMBaseObjectRef component = NULL;
        result = create(codec, allocator, &component);
        if (!result && !VTVideoDecoderGetCMBaseObject(component)) result = kVTVideoDecoderUnsupportedDataFormatErr;
        if (!result) {
            MineVTPluginDecoder *decoder = [[MineVTPluginDecoder alloc] initWithComponent:component format:format
                                                attributes:(NSDictionary *)attributes callback:callback];
            result = decoder ? [decoder start] : kVTAllocationFailedErr;
            if (!result) *out = (VTDecompressionSessionRef)decoder;
            else [decoder release];
        }
        CFRelease(component);
        if (!result) break;
    }
    return result;
}
