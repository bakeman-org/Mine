/* SPDX-License-Identifier: MIT
 * Native video decoder. Decode operations are synchronous and callbacks execute
 * on the calling guest thread, never on a native FFmpeg/driver thread.
 */
#import <VideoToolbox/VideoToolbox.h>
#import "PluginDecoder.h"
#import <mine/media_private.h>
#import <mine/prores_abi.h>
#import <Foundation/NSObjCRuntime.h>
#import <Foundation/NSNumber.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
CFStringRef const kVTVideoDecoderSpecification_EnableHardwareAcceleratedVideoDecoder=(CFStringRef)@"EnableHardwareAcceleratedVideoDecoder";
CFStringRef const kVTVideoDecoderSpecification_RequireHardwareAcceleratedVideoDecoder=(CFStringRef)@"RequireHardwareAcceleratedVideoDecoder";
CFStringRef const kVTDecompressionPropertyKey_FieldMode=(CFStringRef)@"FieldMode";
CFStringRef const kVTDecompressionPropertyKey_DeinterlaceMode=(CFStringRef)@"DeinterlaceMode";
CFStringRef const kVTDecompressionProperty_FieldMode_DeinterlaceFields=(CFStringRef)@"DeinterlaceFields";
CFStringRef const kVTDecompressionProperty_DeinterlaceMode_Temporal=(CFStringRef)@"Temporal";
typedef struct Pending {
    struct Pending *next;uint64_t token;void *refcon;CMTime pts,duration;BOOL suppressImage;
    CFDictionaryRef attachments;
} Pending;
@interface MineVTSession : NSObject <MineVTDecoderProperties> {
@public uintptr_t decoder;CMVideoFormatDescriptionRef format;CFDictionaryRef attachments;
    OSType packedFormat;
    NSDictionary *pixelAttributes;
    NSArray *pixelFormats;
    VTDecompressionOutputCallbackRecord callback;uint64_t next_token;Pending *pending;pthread_mutex_t mutex;
}
@end
static BOOL isOutputFormatProperty(CFStringRef key) {
    return CFEqual(key,kVTDecompressionPropertyKey_SupportedPixelFormatsOrderedByPerformance) ||
           CFEqual(key,kVTDecompressionPropertyKey_SupportedPixelFormatsOrderedByQuality);
}
@implementation MineVTSession
- (instancetype)init {
    if((self=[super init])) {
        pthread_mutexattr_t attr;pthread_mutexattr_init(&attr);pthread_mutexattr_settype(&attr,PTHREAD_MUTEX_RECURSIVE);
        int e=pthread_mutex_init(&mutex,&attr);pthread_mutexattr_destroy(&attr);if(e){[super dealloc];return nil;}
    }
    return self;
}
- (OSStatus)copyProperty:(CFStringRef)key allocator:(CFAllocatorRef)allocator out:(CFTypeRef *)out {
    pthread_mutex_lock(&mutex);
    OSStatus status = 0;
    if (!decoder) status = kVTInvalidSessionErr;
    else if (CFEqual(key,kVTDecompressionPropertyKey_UsingHardwareAcceleratedVideoDecoder))
        *out = CFRetain(packedFormat?kCFBooleanFalse:kCFBooleanTrue);
    else if (isOutputFormatProperty(key))
        *out = (CFTypeRef)[pixelFormats retain];
    else status = kVTPropertyNotSupportedErr;
    pthread_mutex_unlock(&mutex);
    return status;
}
- (OSStatus)copySupportedProperties:(CFDictionaryRef *)out {
    pthread_mutex_lock(&mutex);
    OSStatus status = decoder ? 0 : kVTInvalidSessionErr;
    if (!status) {
        NSDictionary *readOnly = @{(id)kVTPropertyReadWriteStatusKey:(id)kVTPropertyReadWriteStatus_ReadOnly};
        *out = (CFDictionaryRef)[@{
            (id)kVTDecompressionPropertyKey_UsingHardwareAcceleratedVideoDecoder:
                @{(id)kVTPropertyReadWriteStatusKey:(id)kVTPropertyReadWriteStatus_ReadOnly,
                  (id)kVTPropertyTypeKey:(id)kVTPropertyType_Boolean},
            (id)kVTDecompressionPropertyKey_SupportedPixelFormatsOrderedByQuality:readOnly,
            (id)kVTDecompressionPropertyKey_SupportedPixelFormatsOrderedByPerformance:readOnly
        } retain];
    }
    pthread_mutex_unlock(&mutex);
    return status;
}
- (OSStatus)setProperty:(CFStringRef)key value:(CFTypeRef)value {
    pthread_mutex_lock(&mutex);
    OSStatus status = kVTPropertyNotSupportedErr;
    if (!decoder) status = kVTInvalidSessionErr;
    else if (CFEqual(key,kVTDecompressionPropertyKey_UsingHardwareAcceleratedVideoDecoder) ||
             isOutputFormatProperty(key)) status = kVTPropertyReadOnlyErr;
    pthread_mutex_unlock(&mutex);
    return status;
}
- (void)dealloc {
    VTDecompressionSessionInvalidate((VTDecompressionSessionRef)self);
    CFRelease(format);CFRelease(attachments);[pixelFormats release];[pixelAttributes release];
    pthread_mutex_destroy(&mutex);[super dealloc];
}
@end
static Boolean hevc_format(CMVideoCodecType codec) {
    return codec==kCMVideoCodecType_HEVC || codec=='hev1';
}
static CFDataRef decoder_configuration(CMFormatDescriptionRef format) {
    CFDictionaryRef extensions=CMFormatDescriptionGetExtensions(format);
    CFDictionaryRef atoms=CFDictionaryGetValue(extensions,kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms);
    if(![(id)atoms isKindOfClass:NSDictionary.class])return NULL;
    CMVideoCodecType codec=CMFormatDescriptionGetMediaSubType(format);
    CFStringRef atom=codec==kCMVideoCodecType_AV1?CFSTR("av1C"):hevc_format(codec)?CFSTR("hvcC"):CFSTR("avcC");
    id configuration=(id)CFDictionaryGetValue(atoms,atom);
    return [configuration isKindOfClass:NSData.class]?(CFDataRef)configuration:NULL;
}
static NSArray *accepted_pixel_formats(NSArray *formats,CFDictionaryRef attributes) {
    id chroma=(id)CFDictionaryGetValue(attributes,kCVPixelBufferPixelFormatTypeKey);
    NSMutableArray *accepted=[NSMutableArray array];
    for(NSNumber *pixelFormat in formats) {
        if(!chroma || ([chroma isKindOfClass:NSArray.class]?[chroma containsObject:pixelFormat]
                                                           :[pixelFormat isEqual:chroma]))
            [accepted addObject:pixelFormat];
    }
    return accepted;
}
static OSStatus create_prores_decoder(MineVTSession *session,CMVideoFormatDescriptionRef format,
                                     CFDictionaryRef specification,CFDictionaryRef attributes) {
    id enabled=(id)CFDictionaryGetValue(specification,kVTVideoDecoderSpecification_EnableHardwareAcceleratedVideoDecoder);
    id required=(id)CFDictionaryGetValue(specification,kVTVideoDecoderSpecification_RequireHardwareAcceleratedVideoDecoder);
    if((enabled && ![enabled isKindOfClass:NSNumber.class]) ||
       (required && ![required isKindOfClass:NSNumber.class]))return kVTParameterErr;
    if([required boolValue])return kVTCouldNotFindVideoDecoderErr;

    const CFStringRef compatibilityKeys[]={
        kCVPixelBufferMetalCompatibilityKey,kCVPixelBufferOpenGLCompatibilityKey,
        kCVPixelBufferIOSurfaceOpenGLTextureCompatibilityKey,kCVPixelBufferOpenGLTextureCacheCompatibilityKey
    };
    for(size_t i=0;i<sizeof(compatibilityKeys)/sizeof(*compatibilityKeys);i++) {
        id requested=(id)CFDictionaryGetValue(attributes,compatibilityKeys[i]);
        if(requested && ![requested isKindOfClass:NSNumber.class])return kVTParameterErr;
        if([requested boolValue])return kVTVideoDecoderUnsupportedDataFormatErr;
    }
    CMVideoCodecType codec=CMFormatDescriptionGetMediaSubType(format);
    NSNumber *ayuv=@(kCVPixelFormatType_4444AYpCbCr16),*yuv=@(kCVPixelFormatType_422YpCbCr16);
    NSArray *formats=mine_prores_profile(codec)>=4?@[ayuv,yuv]:@[yuv,ayuv];
    NSArray *accepted=accepted_pixel_formats(formats,attributes);
    if(!accepted.count)return kVTVideoDecoderUnsupportedDataFormatErr;
    OSType selected=[accepted.firstObject unsignedIntValue];
    if(selected==kCVPixelFormatType_422YpCbCr16) {
        id left=(id)CFDictionaryGetValue(attributes,kCVPixelBufferExtendedPixelsLeftKey);
        if(left && ![left isKindOfClass:NSNumber.class])return kVTParameterErr;
        // v216 shares Cb and Cr across each two-pixel group.
        if([left unsignedIntegerValue]&1)return kVTVideoDecoderUnsupportedDataFormatErr;
    }

    CMVideoDimensions dimensions=CMVideoFormatDescriptionGetDimensions(format);
    id width=(id)CFDictionaryGetValue(attributes,kCVPixelBufferWidthKey);
    id height=(id)CFDictionaryGetValue(attributes,kCVPixelBufferHeightKey);
    if((width && ![width isKindOfClass:NSNumber.class]) ||
       (height && ![height isKindOfClass:NSNumber.class]))return kVTParameterErr;
    if((width && [width doubleValue]!=dimensions.width) ||
       (height && [height doubleValue]!=dimensions.height))return kVTVideoDecoderUnsupportedDataFormatErr;

    int status=mine_decode_create_video(codec,MINE_DECODE_OUTPUT_DEFAULT,NULL,0,
                                        dimensions.width,dimensions.height,&session->decoder);
    if(status==MINE_DECODE_UNAVAILABLE)return kVTCouldNotFindVideoDecoderErr;
    if(status==MINE_DECODE_INVALID)return kVTParameterErr;
    if(status)return kVTAllocationFailedErr;
    session->pixelFormats=[accepted copy];
    session->packedFormat=selected;
    NSMutableDictionary *pixelAttributes=[NSMutableDictionary dictionary];
    if(attributes)[pixelAttributes addEntriesFromDictionary:(NSDictionary *)attributes];
    pixelAttributes[(id)kCVPixelBufferPixelFormatTypeKey]=accepted.firstObject;
    session->pixelAttributes=[pixelAttributes copy];
    return 0;
}
Boolean VTIsHardwareDecodeSupported(CMVideoCodecType codec) { return mine_decode_supported(codec); }
OSStatus VTDecompressionSessionCreate(CFAllocatorRef allocator,CMVideoFormatDescriptionRef format,CFDictionaryRef specification,CFDictionaryRef attributes,const VTDecompressionOutputCallbackRecord *callback,VTDecompressionSessionRef *out) {
    if(!out)return kVTParameterErr;*out=NULL;
    if((allocator && allocator!=kCFAllocatorSystemDefault) || !format || !callback || !callback->decompressionOutputCallback)return kVTParameterErr;
    if ((specification && ![(id)specification isKindOfClass:[NSDictionary class]]) ||
        (attributes && ![(id)attributes isKindOfClass:[NSDictionary class]])) return kVTParameterErr;
    CMVideoCodecType codec=CMFormatDescriptionGetMediaSubType(format);
    BOOL av1=codec==kCMVideoCodecType_AV1;
    BOOL prores=mine_prores_profile(codec)>=0;
    if ((codec!=kCMVideoCodecType_H264 && codec!='avc3' && !hevc_format(codec) && !av1 && !prores) ||
        [(NSDictionary *)specification objectForKey:@"DecoderID"])
        return MineVTCreatePluginDecoder(allocator, format, specification, attributes, callback, out);
    if(prores) {
        if(CMFormatDescriptionGetMediaType(format)!='vide')return kVTParameterErr;
        MineVTSession *session=[MineVTSession new];if(!session)return kVTAllocationFailedErr;
        OSStatus status=create_prores_decoder(session,format,specification,attributes);
        if(status) {
            [session release];
            if(status==kVTCouldNotFindVideoDecoderErr || status==kVTVideoDecoderUnsupportedDataFormatErr) {
                OSStatus plugin=MineVTCreatePluginDecoder(allocator,format,specification,attributes,callback,out);
                if(plugin!=kVTCouldNotFindVideoDecoderErr)return plugin;
            }
            return status;
        }
        session->format=(CMVideoFormatDescriptionRef)CFRetain(format);
        session->callback=*callback;session->next_token=1;
        *out=(VTDecompressionSessionRef)session;return 0;
    }
    NSNumber *enabled=(id)CFDictionaryGetValue(specification,kVTVideoDecoderSpecification_EnableHardwareAcceleratedVideoDecoder);
    NSNumber *required=(id)CFDictionaryGetValue(specification,kVTVideoDecoderSpecification_RequireHardwareAcceleratedVideoDecoder);
    if(enabled && !enabled.boolValue)return MineVTCreatePluginDecoder(allocator,format,specification,attributes,callback,out);
    CFDataRef extra=decoder_configuration(format);CFIndex bytes=CFDataGetLength(extra);
    if(bytes<=0 || bytes>UINT32_MAX)return kVTVideoDecoderBadDataErr;
    const uint8_t *configuration=CFDataGetBytePtr(extra);
    uint8_t bitDepth=8;
    if(hevc_format(codec))mine_hevc_420_profile(configuration,(uint32_t)bytes,&bitDepth);
    if(av1 && !mine_av1_420_config(configuration,(uint32_t)bytes,&bitDepth))
        return configuration[0]==0x81 && bytes>=4?kVTVideoDecoderUnsupportedDataFormatErr:kVTVideoDecoderBadDataErr;
    NSArray *nativeFormats=bitDepth==10?@[@(kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange),
                                    @(kCVPixelFormatType_420YpCbCr10BiPlanarFullRange)]
                                 :@[@(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)];
    if(av1 && bitDepth==8)nativeFormats=[nativeFormats arrayByAddingObject:@(kCVPixelFormatType_420YpCbCr8BiPlanarFullRange)];
    NSArray *accepted=accepted_pixel_formats(nativeFormats,attributes);
    if(!accepted.count)return kVTVideoDecoderUnsupportedDataFormatErr;
    CMVideoDimensions dimensions=CMVideoFormatDescriptionGetDimensions(format);
    NSNumber *width=(id)CFDictionaryGetValue(attributes,kCVPixelBufferWidthKey),*height=(id)CFDictionaryGetValue(attributes,kCVPixelBufferHeightKey);
    if((width && width.intValue!=dimensions.width) || (height && height.intValue!=dimensions.height))return kVTVideoDecoderUnsupportedDataFormatErr;
    MineVTSession *session=[MineVTSession new];if(!session)return kVTAllocationFailedErr;
    NSNumber *metal=(id)CFDictionaryGetValue(attributes,kCVPixelBufferMetalCompatibilityKey);
    NSNumber *openGL=(id)CFDictionaryGetValue(attributes,kCVPixelBufferOpenGLCompatibilityKey);
    NSNumber *surfaceGL=(id)CFDictionaryGetValue(attributes,kCVPixelBufferIOSurfaceOpenGLTextureCompatibilityKey);
    uint32_t output=openGL.boolValue||surfaceGL.boolValue?MINE_DECODE_OUTPUT_GL:
                    metal.boolValue?MINE_DECODE_OUTPUT_METAL:MINE_DECODE_OUTPUT_DEFAULT;
    int status=mine_decode_create_video(codec,output,configuration,(uint32_t)bytes,
                                        dimensions.width,dimensions.height,&session->decoder);
    if(status) {
        [session release];
        if(required.boolValue)
            return status==MINE_DECODE_UNAVAILABLE?kVTCouldNotFindVideoDecoderErr:kVTVideoDecoderBadDataErr;
        return status == MINE_DECODE_UNAVAILABLE ? MineVTCreatePluginDecoder(allocator,format,specification,attributes,callback,out) : kVTVideoDecoderBadDataErr;
    }
    session->pixelFormats=[accepted copy];
    session->format=(CMVideoFormatDescriptionRef)CFRetain(format);
    session->attachments=(CFDictionaryRef)CFRetain(CMFormatDescriptionGetExtensions(format));session->callback=*callback;session->next_token=1;
    *out=(VTDecompressionSessionRef)session;return 0;
}
static int64_t microseconds(CMTime time) {
    if(!CMTIME_IS_VALID(time) || time.timescale<=0)return INT64_MIN;
    __int128 value=(__int128)time.value*1000000/time.timescale;
    return value>INT64_MAX || value<INT64_MIN?INT64_MIN:(int64_t)value;
}
static void free_pending(Pending *pending) {
    CFRelease(pending->attachments);
    free(pending);
}
static Pending *unlink_pending(MineVTSession *session,uint64_t token) {
    Pending **link=&session->pending;
    while(*link && (*link)->token!=token)link=&(*link)->next;
    Pending *pending=*link;
    if(pending)*link=pending->next;
    return pending;
}
static OSStatus copy_packed_pixel(MineVTSession *session,const mine_decode_image *image,
                                  CFDictionaryRef attachments,CVPixelBufferRef *out) {
    OSType format=session->packedFormat;
    CVPixelBufferRef pixel=NULL;
    CVReturn created=CVPixelBufferCreate(NULL,image->width,image->height,format,
                                        (CFDictionaryRef)session->pixelAttributes,&pixel);
    if(created)return created==kCVReturnAllocationFailed?kVTAllocationFailedErr:kVTVideoDecoderUnsupportedDataFormatErr;
    if(CVPixelBufferLockBaseAddress(pixel,0)) {
        CVPixelBufferRelease(pixel);
        return kVTAllocationFailedErr;
    }
    size_t stride=CVPixelBufferGetBytesPerRow(pixel);
    size_t rowBytes=8*(format==kCVPixelFormatType_4444AYpCbCr16?image->width:(image->width+1)/2);
    uint64_t capacity=(uint64_t)stride*(image->height-1)+rowBytes;
    int status=mine_decode_image_copy_packed(image->frame,format,CVPixelBufferGetBaseAddress(pixel),
                                             (uint32_t)stride,capacity);
    CVPixelBufferUnlockBaseAddress(pixel,0);
    if(status) {
        CVPixelBufferRelease(pixel);
        return status==MINE_DECODE_UNAVAILABLE?kVTVideoDecoderUnsupportedDataFormatErr:kVTVideoDecoderBadDataErr;
    }
    if(attachments)CVBufferSetAttachments(pixel,attachments,kCVAttachmentMode_ShouldPropagate);
    *out=pixel;
    return 0;
}
static OSStatus receive_frames(MineVTSession *session) {
    while(session->decoder) {
        mine_decode_image image;int e=mine_decode_receive_surface(session->decoder,&image);
        if(e==MINE_DECODE_AGAIN || e==MINE_DECODE_END)return 0;
        if(e)return kVTVideoDecoderBadDataErr;
        Pending *pending=unlink_pending(session,image.token);
        if(!pending){mine_decode_image_release(image.frame);return kVTVideoDecoderBadDataErr;}
        if (pending->suppressImage) {
            // Still decode reference pictures needed by later frames. The
            // caller only requested that we omit its image from the callback.
            mine_decode_image_release(image.frame);
            session->callback.decompressionOutputCallback(session->callback.decompressionOutputRefCon,
                pending->refcon,0,0,NULL,pending->pts,pending->duration);
            free_pending(pending);
            continue;
        }
        CVPixelBufferRef pixel=NULL;
        OSStatus status=0;
        if(session->packedFormat)status=copy_packed_pixel(session,&image,pending->attachments,&pixel);
        else if(![session->pixelFormats containsObject:@(image.pixel_format)])status=kVTVideoDecoderUnsupportedDataFormatErr;
        else {
            pixel=mine_cv_pixel_from_decode_image(&image,session->attachments);
            if(!pixel)status=kVTAllocationFailedErr;
        }
        if(image.frame)mine_decode_image_release(image.frame);
        session->callback.decompressionOutputCallback(session->callback.decompressionOutputRefCon,
            pending->refcon,status,0,pixel,pending->pts,pending->duration);
        CVPixelBufferRelease(pixel);free_pending(pending);
        if(status)return status;
    }
    return kVTInvalidSessionErr;
}
static OSStatus complete_pending_frames(MineVTSession *session) {
    OSStatus result=session->decoder?0:kVTInvalidSessionErr;
    if(!result && session->packedFormat)return session->pending?kVTVideoDecoderBadDataErr:0;
    /* The H.264 host decoder can retain reordered pictures after DecodeFrame.
     * A length-prefixed end_sequence NAL asks the locked decoder to emit one
     * delayed picture without entering avcodec's terminal NULL-packet drain or
     * flushing its reference frames. Each accepted picture keeps its own token.
     * Repeat only while progress is made; a malformed/incomplete frame is an
     * error, rather than a successful wait with undelivered callbacks. */
    if(!result && session->pending) {
        if(CMFormatDescriptionGetMediaSubType(session->format)==kCMVideoCodecType_AV1) {
            result=receive_frames(session);
            // The AV1 decoder emits the visible frame in its temporal unit.
            // Units containing only reference updates produce no image.
            while(!result && session->decoder && session->pending) {
                Pending *pending=session->pending;session->pending=pending->next;
                session->callback.decompressionOutputCallback(session->callback.decompressionOutputRefCon,
                    pending->refcon,0,kVTDecodeInfo_FrameDropped,NULL,pending->pts,pending->duration);
                free_pending(pending);
            }
            return result;
        }
        if(hevc_format(CMFormatDescriptionGetMediaSubType(session->format))) {
            if(mine_decode_output_pending(session->decoder)!=MINE_DECODE_OK)
                return kVTVideoDecoderBadDataErr;
            result=receive_frames(session);
            return !result && session->pending ? kVTVideoDecoderBadDataErr : result;
        }
        CFDataRef extra=decoder_configuration(session->format);
        if(CFDataGetLength(extra)<5)result=kVTVideoDecoderBadDataErr;
        else {
            unsigned length=(CFDataGetBytePtr(extra)[4]&3)+1;
            uint8_t endSequence[5]={0};endSequence[length-1]=1;endSequence[length]=10;
            while(!result && session->pending) {
                size_t before=0,after=0;
                for(Pending *p=session->pending;p;p=p->next)before++;
                int e=mine_decode_send(session->decoder,endSequence,length+1,INT64_MIN,INT64_MIN,0);
                if(e && e!=MINE_DECODE_AGAIN)result=kVTVideoDecoderBadDataErr;
                if(!result)result=receive_frames(session);
                for(Pending *p=session->pending;p;p=p->next)after++;
                if(!result && after>=before)result=kVTVideoDecoderBadDataErr;
            }
        }
    }
    return result;
}
OSStatus VTDecompressionSessionDecodeFrame(VTDecompressionSessionRef value,CMSampleBufferRef sample,VTDecodeFrameFlags flags,void *refcon,VTDecodeInfoFlags *outFlags) {
    if ([(id)value isKindOfClass:[MineVTPluginDecoder class]])
        return [(MineVTPluginDecoder *)value decode:sample flags:flags refcon:refcon info:outFlags];
    if(outFlags)*outFlags=0;
    if(!value || !sample || (flags&~MineVTDecodeFlags))return kVTParameterErr;
    MineVTSession *session=(MineVTSession *)value;CFRetain(session);pthread_mutex_lock(&session->mutex);
    OSStatus result=0;CMBlockBufferRef contiguous=NULL;
    if(!session->decoder){result=kVTInvalidSessionErr;goto done;}
    CMFormatDescriptionRef sampleFormat=CMSampleBufferGetFormatDescription(sample);
    if(!VTDecompressionSessionCanAcceptFormatDescription(value,sampleFormat)){result=kVTVideoDecoderUnsupportedDataFormatErr;goto done;}
    if(session->packedFormat && (!CMSampleBufferDataIsReady(sample) || CMSampleBufferGetNumSamples(sample)!=1)) {
        result=kVTVideoDecoderBadDataErr;goto done;
    }
    CMBlockBufferRef block=CMSampleBufferGetDataBuffer(sample);char *data=NULL;size_t available=0,total=0;
    if(CMBlockBufferGetDataPointer(block,0,&available,&total,&data)){result=kVTVideoDecoderBadDataErr;goto done;}
    size_t length=CMSampleBufferGetTotalSampleSize(sample) ?: total;
    if(!length || length>total || length>UINT32_MAX){result=kVTVideoDecoderBadDataErr;goto done;}
    if(available<length) {
        OSStatus status=CMBlockBufferCreateContiguous(NULL,block,NULL,NULL,0,length,0,&contiguous);
        if(status || CMBlockBufferGetDataPointer(contiguous,0,NULL,NULL,&data)){result=kVTVideoDecoderBadDataErr;goto done;}
    }
    Pending *pending=calloc(1,sizeof(*pending));if(!pending){result=kVTAllocationFailedErr;goto done;}
    pending->token=session->next_token++;pending->refcon=refcon;pending->pts=CMSampleBufferGetPresentationTimeStamp(sample);pending->duration=CMSampleBufferGetDuration(sample);
    pending->suppressImage=(flags&kVTDecodeFrame_DoNotOutputFrame)!=0;
    if(session->packedFormat)pending->attachments=(CFDictionaryRef)CFRetain(CMFormatDescriptionGetExtensions(sampleFormat));
    int e=mine_decode_send(session->decoder,(uint8_t *)data,length,microseconds(pending->pts),microseconds(CMSampleBufferGetDecodeTimeStamp(sample)),pending->token);
    if(e==MINE_DECODE_AGAIN) {
        result=receive_frames(session);
        if(!result)e=mine_decode_send(session->decoder,(uint8_t *)data,length,microseconds(pending->pts),microseconds(CMSampleBufferGetDecodeTimeStamp(sample)),pending->token);
    }
    if(e || result){free_pending(pending);if(!result)result=kVTVideoDecoderBadDataErr;goto done;}
    uint64_t token=pending->token;
    pending->next=session->pending;session->pending=pending;result=receive_frames(session);
    if(session->packedFormat) {
        // Slice-threaded ProRes completes the single frame in this packet.
        // Discard its record when the codec rejects the packet during receive.
        Pending *unfinished=unlink_pending(session,token);
        if(unfinished){free_pending(unfinished);if(!result)result=kVTVideoDecoderBadDataErr;}
        goto done;
    }
    /* Without temporal processing, do not retain decoded pictures merely to
     * return them in display order. Asynchronous permission does not require
     * asynchronous execution; all callbacks still run on this guest thread. */
    if(!result && !(flags&kVTDecodeFrame_EnableTemporalProcessing))result=complete_pending_frames(session);
done:
    CFRelease(contiguous);pthread_mutex_unlock(&session->mutex);CFRelease(session);return result;
}
Boolean VTDecompressionSessionCanAcceptFormatDescription(VTDecompressionSessionRef value,CMFormatDescriptionRef format) {
    if ([(id)value isKindOfClass:[MineVTPluginDecoder class]]) return [(MineVTPluginDecoder *)value accepts:format];
    if(!value || !format)return 0;MineVTSession *session=(MineVTSession *)value;
    pthread_mutex_lock(&session->mutex);
    CMVideoDimensions a=CMVideoFormatDescriptionGetDimensions(session->format),b=CMVideoFormatDescriptionGetDimensions(format);
    Boolean accepted=session->decoder && CMFormatDescriptionGetMediaType(format)=='vide' &&
        CMFormatDescriptionGetMediaSubType(format)==CMFormatDescriptionGetMediaSubType(session->format) &&
        a.width==b.width && a.height==b.height;
    if(accepted && !session->packedFormat) {
        CFDataRef x=decoder_configuration(session->format),y=decoder_configuration(format);CFIndex bytes=CFDataGetLength(x);
        accepted=bytes>0 && bytes==CFDataGetLength(y) && !memcmp(CFDataGetBytePtr(x),CFDataGetBytePtr(y),bytes);
    }
    pthread_mutex_unlock(&session->mutex);
    return accepted;
}
OSStatus VTDecompressionSessionFinishDelayedFrames(VTDecompressionSessionRef value) {
    if (!value) return kVTParameterErr;
    if ([(id)value isKindOfClass:[MineVTPluginDecoder class]])
        return [(MineVTPluginDecoder *)value finishDelayedFrames];
    MineVTSession *session = (MineVTSession *)CFRetain(value);
    pthread_mutex_lock(&session->mutex);
    OSStatus result = complete_pending_frames(session);
    pthread_mutex_unlock(&session->mutex);
    CFRelease(session);
    return result;
}
OSStatus VTDecompressionSessionWaitForAsynchronousFrames(VTDecompressionSessionRef value) {
    if ([(id)value isKindOfClass:[MineVTPluginDecoder class]])
        return [(MineVTPluginDecoder *)value waitForFrames];
    // Native decode delivers callbacks synchronously while completing delayed pictures.
    return VTDecompressionSessionFinishDelayedFrames(value);
}
void VTDecompressionSessionInvalidate(VTDecompressionSessionRef value) {
    if ([(id)value isKindOfClass:[MineVTPluginDecoder class]]) { [(MineVTPluginDecoder *)value invalidate]; return; }
    if(!value)return;MineVTSession *session=(MineVTSession *)value;pthread_mutex_lock(&session->mutex);
    mine_decode_destroy(session->decoder);session->decoder=0;Pending *pending=session->pending;session->pending=NULL;
    while(pending) {
        Pending *next=pending->next;
        session->callback.decompressionOutputCallback(session->callback.decompressionOutputRefCon,pending->refcon,kVTInvalidSessionErr,kVTDecodeInfo_FrameDropped,NULL,pending->pts,pending->duration);
        free_pending(pending);pending=next;
    }
    pthread_mutex_unlock(&session->mutex);
}
