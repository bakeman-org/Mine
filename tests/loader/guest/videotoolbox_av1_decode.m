// SPDX-License-Identifier: MIT
#import <AVFoundation/AVFoundation.h>
#import <VideoToolbox/VideoToolbox.h>
#include <mine/decode_abi.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum { width=320, height=192, frames=42, fps=24 };
#define CHECK(expression) do { if (!(expression)) { \
    fprintf(stderr,"AV1 decode line %d: %s\n",__LINE__,#expression); exit(1); \
} } while (0)

typedef struct {
    OSType pixelFormat;
    unsigned bytesPerSample;
    unsigned count;
    CVPixelBufferRef last;
} Sink;

static void verifyFormat(CMFormatDescriptionRef format,BOOL full,BOOL high) {
    CHECK(format && CMFormatDescriptionGetMediaSubType(format)==kCMVideoCodecType_AV1);
    NSDictionary *atoms=(id)CMFormatDescriptionGetExtension(format,kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms);
    NSData *configuration=atoms[@"av1C"];
    uint8_t depth;
    CHECK(configuration.length>=4 && mine_av1_420_config(configuration.bytes,(uint32_t)configuration.length,&depth));
    CHECK(depth==(high?10:8));
    CHECK(CFEqual(CMFormatDescriptionGetExtension(format,kCMFormatDescriptionExtension_FullRangeVideo),
                  full?kCFBooleanTrue:kCFBooleanFalse));
}

static void writePixels(Sink *sink,CVPixelBufferRef image) {
    CHECK(!CVPixelBufferLockBaseAddress(image,kCVPixelBufferLock_ReadOnly));
    const size_t rowBytes=width*sink->bytesPerSample;
    for (unsigned plane=0;plane<2;plane++) {
        const uint8_t *data=CVPixelBufferGetBaseAddressOfPlane(image,plane);
        size_t stride=CVPixelBufferGetBytesPerRowOfPlane(image,plane);
        size_t rows=CVPixelBufferGetHeightOfPlane(image,plane);
        CHECK(data && stride>=rowBytes && rows==(plane?height/2:height));
        for (size_t row=0;row<rows;row++)CHECK(fwrite(data+row*stride,1,rowBytes,stdout)==rowBytes);
    }
    CHECK(!CVPixelBufferUnlockBaseAddress(image,kCVPixelBufferLock_ReadOnly));
}

static void accept(Sink *sink,CVPixelBufferRef image,CMTime pts,CMTime duration) {
    CHECK(sink->count<frames &&
          CMTimeCompare(pts,CMTimeMake(sink->count,fps))==0 && CMTimeCompare(duration,CMTimeMake(1,fps))==0);
    CHECK(image && CVPixelBufferGetPixelFormatType(image)==sink->pixelFormat &&
          CVPixelBufferGetWidth(image)==width && CVPixelBufferGetHeight(image)==height &&
          CVPixelBufferGetPlaneCount(image)==2 && CVPixelBufferGetIOSurface(image));
    CHECK(CFEqual(CVBufferGetAttachment(image,kCVImageBufferColorPrimariesKey,NULL),kCVImageBufferColorPrimaries_ITU_R_709_2));
    if(++sink->count==frames)sink->last=CVPixelBufferRetain(image);
    else writePixels(sink,image);
}

static void decoded(void *context,void *source,OSStatus status,VTDecodeInfoFlags flags,CVImageBufferRef image,
                    CMTime pts,CMTime duration) {
    Sink *sink=context;
    CHECK(!status && !(flags&kVTDecodeInfo_FrameDropped) && (uintptr_t)source==sink->count+1);
    accept(sink,image,pts,duration);
}

static void decodeDirect(AVURLAsset *asset,AVAssetTrack *track,NSDictionary *attributes,Sink *sink,BOOL full,BOOL high) {
    AVSampleCursor *cursor=[track makeSampleCursorAtFirstSampleInDecodeOrder];
    AVSampleBufferGenerator *generator=[[AVSampleBufferGenerator alloc]initWithAsset:asset timebase:NULL];
    CHECK(cursor && generator && VTIsHardwareDecodeSupported(kCMVideoCodecType_AV1));
    VTDecompressionSessionRef session=NULL;
    VTDecompressionOutputCallbackRecord callback={decoded,sink};
    NSDictionary *specification=@{(id)kVTVideoDecoderSpecification_RequireHardwareAcceleratedVideoDecoder:@YES};
    for (unsigned index=0;index<frames;index++) {
        AVSampleBufferRequest *request=[[AVSampleBufferRequest alloc]initWithStartCursor:cursor];
        NSError *error=nil;
        CMSampleBufferRef sample=[generator createSampleBufferForRequest:request error:&error];
        [request release];
        CHECK(sample && !error);
        CMFormatDescriptionRef format=CMSampleBufferGetFormatDescription(sample);
        if(!session) {
            verifyFormat(format,full,high);
            OSStatus status=VTDecompressionSessionCreate(NULL,format,(CFDictionaryRef)specification,
                (CFDictionaryRef)attributes,&callback,&session);
            if(status)fprintf(stderr,"AV1 hardware session creation failed with %d\n",status);
            CHECK(!status && session);
        }
        OSStatus status=VTDecompressionSessionDecodeFrame(session,sample,
            index%2?kVTDecodeFrame_EnableTemporalProcessing:0,(void *)(uintptr_t)(index+1),NULL);
        if(status)fprintf(stderr,"AV1 decode frame %u failed with %d\n",index,status);
        CHECK(!status);
        CFRelease(sample);
        CHECK([cursor stepInDecodeOrderByCount:1]==(index+1<frames?1:0));
    }
    CHECK(!VTDecompressionSessionWaitForAsynchronousFrames(session));
    VTDecompressionSessionInvalidate(session);
    CFRelease(session);
    [generator release];
}

static void decodeReader(AVURLAsset *asset,AVAssetTrack *track,NSDictionary *attributes,Sink *sink) {
    NSError *error=nil;
    AVAssetReader *reader=[AVAssetReader assetReaderWithAsset:asset error:&error];
    AVAssetReaderTrackOutput *output=[AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:track outputSettings:attributes];
    CHECK(reader && !error && [reader canAddOutput:output]);
    output.alwaysCopiesSampleData=NO;
    [reader addOutput:output];
    BOOL started=[reader startReading];
    if(!started)fprintf(stderr,"AV1 AssetReader could not start: %s\n",reader.error.description.UTF8String);
    CHECK(started);
    for(CMSampleBufferRef sample;(sample=[output copyNextSampleBuffer]);CFRelease(sample))
        accept(sink,CMSampleBufferGetImageBuffer(sample),CMSampleBufferGetPresentationTimeStamp(sample),CMSampleBufferGetDuration(sample));
    if(reader.error)fprintf(stderr,"AV1 AssetReader: %s\n",reader.error.description.UTF8String);
    CHECK(reader.status==AVAssetReaderStatusCompleted);
}

static void rejectInvalidConfiguration(void) {
    const uint8_t unsupported[]={0x81,0x20,0x0c,0};
    const uint8_t malformed[]={0x80,0x00,0x0c,0};
    const uint8_t *records[]={unsupported,malformed};
    const OSStatus expected[]={kVTVideoDecoderUnsupportedDataFormatErr,kVTVideoDecoderBadDataErr};
    VTDecompressionOutputCallbackRecord callback={decoded,NULL};
    NSDictionary *required=@{(id)kVTVideoDecoderSpecification_RequireHardwareAcceleratedVideoDecoder:@YES};
    for(unsigned index=0;index<2;index++) {
        NSDictionary *extensions=@{(id)kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms:
            @{@"av1C":[NSData dataWithBytes:records[index] length:4]}};
        CMVideoFormatDescriptionRef format=NULL;
        CHECK(!CMVideoFormatDescriptionCreate(NULL,kCMVideoCodecType_AV1,width,height,(CFDictionaryRef)extensions,&format));
        VTDecompressionSessionRef session=NULL;
        CHECK(VTDecompressionSessionCreate(NULL,format,(CFDictionaryRef)required,NULL,&callback,&session)==expected[index] && !session);
        CFRelease(format);
    }
}

int main(int argc,char **argv) {
    CHECK(argc==6);
    @autoreleasepool {
        BOOL direct=!strcmp(argv[2],"direct"),high=!strcmp(argv[3],"10"),full=!strcmp(argv[4],"full");
        BOOL metal=!strcmp(argv[5],"metal");
        Sink sink={.bytesPerSample=high?2:1};
        sink.pixelFormat=high?(full?kCVPixelFormatType_420YpCbCr10BiPlanarFullRange:kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange):
            (full?kCVPixelFormatType_420YpCbCr8BiPlanarFullRange:kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange);
        NSDictionary *attributes=@{(id)kCVPixelBufferPixelFormatTypeKey:@(sink.pixelFormat),
                                    (id)kCVPixelBufferMetalCompatibilityKey:metal?@YES:@NO};
        AVURLAsset *asset=[AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[1]]] options:nil];
        AVAssetTrack *track=[asset tracksWithMediaType:AVMediaTypeVideo].firstObject;
        CHECK(track);
        verifyFormat((CMFormatDescriptionRef)track.formatDescriptions.firstObject,full,high);
        if(direct) {
            rejectInvalidConfiguration();
            decodeDirect(asset,track,attributes,&sink,full,high);
        } else decodeReader(asset,track,attributes,&sink);
        CHECK(sink.count==frames && sink.last);
        uint64_t received=0,downloads=0;
        mine_decode_transfer_stats(&received,&downloads,NULL,NULL,NULL);
        CHECK(received==frames && downloads==frames-1);
        writePixels(&sink,sink.last);
        CVPixelBufferRelease(sink.last);
    }
    return 0;
}
