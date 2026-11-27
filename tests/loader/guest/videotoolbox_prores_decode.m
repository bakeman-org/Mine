// SPDX-License-Identifier: MIT
#import <AVFoundation/AVFoundation.h>
#import <VideoToolbox/VideoToolbox.h>
#import <VideoToolbox/VTCodecRegistry.h>
#import <VideoToolbox/VTCompressionSession.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define CHECK(test) do { if (!(test)) { \
    fprintf(stderr,"VT ProRes decode line %d: %s\n",__LINE__,#test); exit(1); \
} } while (0)

enum { frames=4, fps=24 };
typedef enum { packetUnchanged, packetBadMagic, packetMissingField } PacketVariant;
static const uintptr_t suppressed=99;

typedef struct {
    size_t width, height;
    OSType format;
    pthread_t caller;
    unsigned count, suppressedCount;
    CVPixelBufferRef last;
} Sink;

static void write_pixels(Sink *sink,CVPixelBufferRef image) {
    CHECK(!CVPixelBufferLockBaseAddress(image,kCVPixelBufferLock_ReadOnly));
    size_t rowBytes=8*(sink->format==kCVPixelFormatType_4444AYpCbCr16?sink->width:(sink->width+1)/2);
    size_t stride=CVPixelBufferGetBytesPerRow(image);
    const uint8_t *base=CVPixelBufferGetBaseAddress(image);
    CHECK(base && stride>=rowBytes && !(stride%64));
    for(size_t row=0;row<sink->height;row++)
        CHECK(fwrite(base+row*stride,1,rowBytes,stdout)==rowBytes);
    CHECK(!CVPixelBufferUnlockBaseAddress(image,kCVPixelBufferLock_ReadOnly));
}

static void decoded(void *context,void *source,OSStatus status,VTDecodeInfoFlags flags,
                    CVImageBufferRef image,CMTime pts,CMTime duration) {
    Sink *sink=context;
    CHECK(!status && !flags && pthread_equal(sink->caller,pthread_self()));
    CHECK(CMTimeCompare(duration,CMTimeMake(1,fps))==0);
    if((uintptr_t)source==suppressed) {
        CHECK(!image && CMTimeCompare(pts,kCMTimeZero)==0);
        sink->suppressedCount++;
        return;
    }
    CHECK(sink->count<frames && (uintptr_t)source==sink->count+1);
    CHECK(CMTimeCompare(pts,CMTimeMake(sink->count,fps))==0);
    CHECK(image && CVPixelBufferGetPixelFormatType(image)==sink->format);
    CHECK(CVPixelBufferGetWidth(image)==sink->width && CVPixelBufferGetHeight(image)==sink->height);
    CHECK(!CVPixelBufferGetPlaneCount(image) && CVPixelBufferGetIOSurface(image));
    CHECK(CFEqual(CVBufferGetAttachment(image,kCVImageBufferColorPrimariesKey,NULL),
                  kCVImageBufferColorPrimaries_ITU_R_709_2));
    CHECK(CFEqual(CVBufferGetAttachment(image,kCVImageBufferYCbCrMatrixKey,NULL),
                  kCVImageBufferYCbCrMatrix_ITU_R_709_2));
    if(++sink->count==frames)sink->last=CVPixelBufferRetain(image);
    else write_pixels(sink,image);
}

static CMSampleBufferRef split_sample(CMSampleBufferRef sample,PacketVariant variant) {
    CMBlockBufferRef data=CMSampleBufferGetDataBuffer(sample), split=NULL;
    size_t size=CMSampleBufferGetTotalSampleSize(sample);
    uint8_t *bytes=malloc(size);
    CHECK(bytes && size>56 && !CMBlockBufferCopyDataBytes(data,0,size,bytes));
    if(variant==packetBadMagic)bytes[4]='x';
    if(variant==packetMissingField) {
        size_t first=8+(bytes[8]<<8)+bytes[9];
        CHECK((bytes[20]&12) && first+8<size);
        size_t firstSize=((size_t)bytes[first+1]<<24)|((size_t)bytes[first+2]<<16)|
                         ((size_t)bytes[first+3]<<8)|bytes[first+4];
        CHECK(firstSize>=8 && firstSize<size-first);
        size=first+firstSize;
        for(unsigned i=0;i<4;i++)bytes[i]=(uint8_t)(size>>(24-8*i));
    }
    size_t half=size/2;
    CHECK(!CMBlockBufferCreateEmpty(NULL,2,0,&split));
    CHECK(!CMBlockBufferAppendMemoryBlock(split,NULL,half,NULL,NULL,0,half,0));
    CHECK(!CMBlockBufferAppendMemoryBlock(split,NULL,size-half,NULL,NULL,0,size-half,0));
    CHECK(!CMBlockBufferReplaceDataBytes(bytes,split,0,size));
    CHECK(!CMBlockBufferIsRangeContiguous(split,0,size));
    CMSampleTimingInfo timing={CMSampleBufferGetDuration(sample),CMSampleBufferGetPresentationTimeStamp(sample),
                               CMSampleBufferGetDecodeTimeStamp(sample)};
    CMSampleBufferRef result=NULL;
    CHECK(!CMSampleBufferCreateReady(NULL,split,CMSampleBufferGetFormatDescription(sample),1,1,&timing,1,&size,&result));
    CFRelease(split);
    free(bytes);
    return result;
}

static VTDecompressionSessionRef session_for(CMFormatDescriptionRef format,Sink *sink,BOOL outputDefault) {
    CMVideoCodecType codec=CMFormatDescriptionGetMediaSubType(format);
    VTDecompressionOutputCallbackRecord callback={decoded,sink};
    CHECK(!VTIsHardwareDecodeSupported(codec));
    NSDictionary *hardware=@{(id)kVTVideoDecoderSpecification_RequireHardwareAcceleratedVideoDecoder:@YES};
    VTDecompressionSessionRef session=(void *)1;
    CHECK(VTDecompressionSessionCreate(NULL,format,(CFDictionaryRef)hardware,NULL,&callback,&session)==
          kVTCouldNotFindVideoDecoderErr && !session);
    NSDictionary *badFormat=@{(id)kCVPixelBufferPixelFormatTypeKey:@(kCVPixelFormatType_32BGRA)};
    CHECK(VTDecompressionSessionCreate(NULL,format,NULL,(CFDictionaryRef)badFormat,&callback,&session)==
          kVTVideoDecoderUnsupportedDataFormatErr && !session);
    NSDictionary *oddPadding=@{
        (id)kCVPixelBufferPixelFormatTypeKey:@(kCVPixelFormatType_422YpCbCr16),
        (id)kCVPixelBufferExtendedPixelsLeftKey:@1, (id)kCVPixelBufferBytesPerRowAlignmentKey:@1
    };
    CHECK(VTDecompressionSessionCreate(NULL,format,NULL,(CFDictionaryRef)oddPadding,&callback,&session)==
          kVTVideoDecoderUnsupportedDataFormatErr && !session);
    NSMutableDictionary *attributes=[NSMutableDictionary dictionaryWithDictionary:@{
        (id)kCVPixelBufferWidthKey:@(sink->width), (id)kCVPixelBufferHeightKey:@(sink->height),
        (id)kCVPixelBufferBytesPerRowAlignmentKey:@64, (id)kCVPixelBufferIOSurfacePropertiesKey:@{},
        (id)kCVPixelBufferExtendedPixelsLeftKey:@2, (id)kCVPixelBufferExtendedPixelsTopKey:@1
    }];
    if(!outputDefault)attributes[(id)kCVPixelBufferPixelFormatTypeKey]=@[@(kCVPixelFormatType_32BGRA),@(sink->format)];
    NSDictionary *software=@{(id)kVTVideoDecoderSpecification_EnableHardwareAcceleratedVideoDecoder:@NO};
    CHECK(!VTDecompressionSessionCreate(NULL,format,outputDefault?NULL:(CFDictionaryRef)software,
                                         (CFDictionaryRef)attributes,&callback,&session) && session);
    CHECK(VTDecompressionSessionCanAcceptFormatDescription(session,format));
    CMVideoFormatDescriptionRef compatible=NULL,different=NULL;
    CHECK(!CMVideoFormatDescriptionCreate(NULL,codec,sink->width,sink->height,NULL,&compatible));
    CHECK(!CMVideoFormatDescriptionCreate(NULL,codec,sink->width+1,sink->height,NULL,&different));
    CHECK(VTDecompressionSessionCanAcceptFormatDescription(session,compatible));
    CHECK(!VTDecompressionSessionCanAcceptFormatDescription(session,different));
    CFRelease(different);
    CFRelease(compatible);

    CFTypeRef property=NULL;
    CHECK(!VTSessionCopyProperty((VTSessionRef)session,kVTDecompressionPropertyKey_UsingHardwareAcceleratedVideoDecoder,
                                  NULL,&property) && CFEqual(property,kCFBooleanFalse));
    CFRelease(property);
    CHECK(VTSessionSetProperty((VTSessionRef)session,kVTDecompressionPropertyKey_UsingHardwareAcceleratedVideoDecoder,
                                kCFBooleanTrue)==kVTPropertyReadOnlyErr);
    CHECK(!VTSessionCopyProperty((VTSessionRef)session,kVTDecompressionPropertyKey_SupportedPixelFormatsOrderedByQuality,
                                  NULL,&property));
    NSArray *formats=(NSArray *)property;
    CHECK(formats.count==(outputDefault?2:1) && [formats.firstObject unsignedIntValue]==sink->format);
    CFRelease(property);
    return session;
}

enum { pluginStatus=-19000 };
static OSStatus fallback_factory(CMVideoCodecType codec,CFAllocatorRef allocator,CMBaseObjectRef *component) {
    *component=NULL;
    return pluginStatus;
}

static void check_plugin_fallback(CMFormatDescriptionRef format,Sink *sink) {
    CMVideoCodecType codec=CMFormatDescriptionGetMediaSubType(format);
    NSString *identity=@"org.mine.tests.prores-decoder";
    NSDictionary *info=@{@"CMClassImplementationID":identity};
    CHECK(!VTRegisterVideoDecoderWithInfo(codec,(CFDictionaryRef)info,fallback_factory));
    VTDecompressionOutputCallbackRecord callback={decoded,sink};
    VTDecompressionSessionRef session=NULL;
    NSDictionary *pluginAttributes=@{(id)kCVPixelBufferPixelFormatTypeKey:@(kCVPixelFormatType_32BGRA)};
    CHECK(VTDecompressionSessionCreate(NULL,format,NULL,(CFDictionaryRef)pluginAttributes,&callback,&session)==
          pluginStatus && !session);
    NSDictionary *selection=@{@"DecoderID":identity};
    CHECK(VTDecompressionSessionCreate(NULL,format,(CFDictionaryRef)selection,NULL,&callback,&session)==
          pluginStatus && !session);
}

int main(int argc,char **argv) {
    CHECK(argc==7);
    @autoreleasepool {
        BOOL outputDefault=!strcmp(argv[3],"default");
        Sink sink={.width=strtoul(argv[4],NULL,10),.height=strtoul(argv[5],NULL,10),.caller=pthread_self(),
                   .format=!strcmp(argv[2],"y416")?kCVPixelFormatType_4444AYpCbCr16:kCVPixelFormatType_422YpCbCr16};
        NSString *path=[NSString stringWithUTF8String:argv[1]];
        AVURLAsset *asset=[AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:path] options:nil];
        AVAssetTrack *track=[asset tracksWithMediaType:AVMediaTypeVideo].firstObject;
        NSError *error=nil;
        AVAssetReader *reader=[AVAssetReader assetReaderWithAsset:asset error:&error];
        AVAssetReaderTrackOutput *output=[AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:track outputSettings:nil];
        CHECK(track && reader && !error && [reader canAddOutput:output]);
        [reader addOutput:output];
        CHECK([reader startReading]);

        VTDecompressionSessionRef session=NULL;
        CMSampleBufferRef lastSample=NULL;
        for(unsigned index=0;index<frames;index++) {
            CMSampleBufferRef sample=[output copyNextSampleBuffer];
            CHECK(sample && CMSampleBufferGetDataBuffer(sample));
            if(!session) {
                session=session_for(CMSampleBufferGetFormatDescription(sample),&sink,outputDefault);
                CMSampleBufferRef invalid=split_sample(sample,packetBadMagic);
                CHECK(VTDecompressionSessionDecodeFrame(session,invalid,0,NULL,NULL)==kVTVideoDecoderBadDataErr);
                CFRelease(invalid);
                if(!strcmp(argv[6],"fields")) {
                    CMSampleBufferRef firstField=split_sample(sample,packetMissingField);
                    CHECK(VTDecompressionSessionDecodeFrame(session,firstField,kVTDecodeFrame_DoNotOutputFrame,
                                                            (void *)suppressed,NULL)==kVTVideoDecoderBadDataErr);
                    CHECK(!sink.suppressedCount);
                    CFRelease(firstField);
                }
                CHECK(!VTDecompressionSessionDecodeFrame(session,sample,kVTDecodeFrame_DoNotOutputFrame,
                                                          (void *)suppressed,NULL));
                CHECK(sink.suppressedCount==1);
                CMSampleBufferRef split=split_sample(sample,packetUnchanged);
                CFRelease(sample);
                sample=split;
            }
            VTDecodeInfoFlags info=UINT32_MAX;
            VTDecodeFrameFlags flags=index%2?kVTDecodeFrame_EnableTemporalProcessing|kVTDecodeFrame_EnableAsynchronousDecompression:0;
            CHECK(!VTDecompressionSessionDecodeFrame(session,sample,flags,(void *)(uintptr_t)(index+1),&info));
            CHECK(!info);
            if(index==1)CHECK(!VTDecompressionSessionFinishDelayedFrames(session));
            if(index+1==frames)lastSample=sample;
            else CFRelease(sample);
        }
        CHECK(![output copyNextSampleBuffer] && reader.status==AVAssetReaderStatusCompleted);
        CHECK(!VTDecompressionSessionWaitForAsynchronousFrames(session));
        CHECK(sink.count==frames && sink.last);
        VTDecompressionSessionInvalidate(session);
        CHECK(!VTDecompressionSessionCanAcceptFormatDescription(session,CMSampleBufferGetFormatDescription(lastSample)));
        CHECK(VTDecompressionSessionDecodeFrame(session,lastSample,0,NULL,NULL)==kVTInvalidSessionErr);
        check_plugin_fallback(CMSampleBufferGetFormatDescription(lastSample),&sink);
        CFRelease(lastSample);
        CFRelease(session);
        write_pixels(&sink,sink.last);
        CVPixelBufferRelease(sink.last);
    }
    return 0;
}
