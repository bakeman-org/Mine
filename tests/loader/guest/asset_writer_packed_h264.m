/* SPDX-License-Identifier: MIT */
#import <AVFoundation/AVFoundation.h>
#import <VideoToolbox/VideoToolbox.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum { width=318,height=182,frames=18,fps=30 };
#define CHECK(...) do { if (!(__VA_ARGS__)) { fprintf(stderr,"line %d: %s\n",__LINE__,#__VA_ARGS__); exit(1); } } while (0)

static uint8_t ysample(unsigned x,unsigned y,unsigned f,BOOL full) {
    return (full ? 0 : 16) + (3*x + 7*y + 19*f)%(full ? 256 : 220);
}
static uint8_t uvSample(unsigned x,unsigned y,unsigned f,BOOL full) {
    return (full ? 0 : 16) + (9*x + 13*y + 11*f)%(full ? 256 : 225);
}

static CVPixelBufferRef frame(unsigned f,BOOL packed,BOOL full) {
    const OSType type=packed?kCVPixelFormatType_422YpCbCr8:
        (full?kCVPixelFormatType_420YpCbCr8BiPlanarFullRange:kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange);
    CVPixelBufferRef image=NULL;
    NSDictionary *attributes=@{(id)kCVPixelBufferBytesPerRowAlignmentKey:@128};
    CHECK(!CVPixelBufferCreate(NULL,width,height,type,(CFDictionaryRef)attributes,&image));
    CVBufferSetAttachment(image,kCVImageBufferColorPrimariesKey,kCVImageBufferColorPrimaries_ITU_R_709_2,kCVAttachmentMode_ShouldPropagate);
    CVBufferSetAttachment(image,kCVImageBufferTransferFunctionKey,
        full?kCVImageBufferTransferFunction_sRGB:kCVImageBufferTransferFunction_ITU_R_709_2,kCVAttachmentMode_ShouldPropagate);
    CVBufferSetAttachment(image,kCVImageBufferYCbCrMatrixKey,kCVImageBufferYCbCrMatrix_ITU_R_709_2,kCVAttachmentMode_ShouldPropagate);
    if (packed && full) CVBufferSetAttachment(image,kCMFormatDescriptionExtension_FullRangeVideo,kCFBooleanTrue,kCVAttachmentMode_ShouldNotPropagate);
    CHECK(!CVPixelBufferLockBaseAddress(image,0));
    if (packed) {
        uint8_t *base=CVPixelBufferGetBaseAddress(image);
        size_t stride=CVPixelBufferGetBytesPerRow(image);
        CHECK(stride>width*2);
        for(unsigned y=0;y<height;++y) {
            uint8_t *row=base+y*stride;memset(row,0xf3,stride);
            for(unsigned x=0;x<width;++x) { row[2*x]=uvSample(x,y,f,full);row[2*x+1]=ysample(x,y,f,full); }
        }
    } else {
        uint8_t *luma=CVPixelBufferGetBaseAddressOfPlane(image,0),*chroma=CVPixelBufferGetBaseAddressOfPlane(image,1);
        size_t yStride=CVPixelBufferGetBytesPerRowOfPlane(image,0),uvStride=CVPixelBufferGetBytesPerRowOfPlane(image,1);
        for(unsigned y=0;y<height;++y)
            for(unsigned x=0;x<width;++x)luma[y*yStride+x]=ysample(x,y,f,full);
        for(unsigned y=0;y<height/2;++y)
            for(unsigned x=0;x<width;++x)chroma[y*uvStride+x]=((unsigned)uvSample(x,y*2,f,full)+uvSample(x,y*2+1,f,full)+1)/2;
    }
    CHECK(!CVPixelBufferUnlockBaseAddress(image,0));
    return image;
}
static void verify(BOOL value,AVAssetWriter *writer) {
    if(!value) {
        fprintf(stderr,"writer status %ld: %s\n",(long)writer.status,writer.error.localizedDescription.UTF8String);
        exit(1);
    }
}
int main(int argc,char **argv) { @autoreleasepool {
    CHECK(argc==4);
    BOOL packed=strcmp(argv[1],"packed")==0, full=strcmp(argv[2],"full")==0;
    NSError *error=nil;
    NSURL *url=[NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[3]]];
    AVAssetWriter *writer=[AVAssetWriter assetWriterWithURL:url fileType:AVFileTypeQuickTimeMovie error:&error];
    CHECK(writer);
    NSDictionary *settings=@{AVVideoCodecKey:AVVideoCodecTypeH264,AVVideoWidthKey:@(width),AVVideoHeightKey:@(height),
        AVVideoCompressionPropertiesKey:@{AVVideoAllowFrameReorderingKey:@NO,AVVideoAverageBitRateKey:@3000000,AVVideoExpectedSourceFrameRateKey:@30}};
    AVAssetWriterInput *input=[AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:settings];
    input.expectsMediaDataInRealTime=YES;
    CHECK([writer canAddInput:input]);[writer addInput:input];
    verify([writer startWriting],writer);
    [writer startSessionAtSourceTime:kCMTimeZero];
    for(unsigned i=0;i<frames;++i) {
        CVPixelBufferRef image=frame(i,packed,full);
        CMVideoFormatDescriptionRef format=NULL;CMSampleBufferRef sample=NULL;
        CHECK(!CMVideoFormatDescriptionCreateForImageBuffer(NULL,image,&format));
        CMSampleTimingInfo timing={CMTimeMake(1,fps),CMTimeMake(i,fps),kCMTimeInvalid};
        CHECK(!CMSampleBufferCreateReadyWithImageBuffer(NULL,image,format,&timing,&sample));
        verify([input appendSampleBuffer:sample],writer);
        CFRelease(sample);CFRelease(format);CVPixelBufferRelease(image);
    }
    [input markAsFinished];verify([writer finishWriting],writer);
    CHECK(writer.status==AVAssetWriterStatusCompleted);
    printf("AVAssetWriter %s %s H.264 frames=%d\n",argv[1],argv[2],frames);
    return 0;
}}
