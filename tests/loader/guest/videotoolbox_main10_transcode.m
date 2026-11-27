// SPDX-License-Identifier: MIT
#import <AVFoundation/AVFoundation.h>
#import <VideoToolbox/VideoToolbox.h>
#include <mine/decode_abi.h>
#include <mine/encode_abi.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum { width = 320, height = 192, frames = 12, fps = 30 };
#define CHECK(condition) do { if (!(condition)) { \
    fprintf(stderr, "Main10 transcode line %d: %s\n", __LINE__, #condition); exit(1); \
} } while (0)

extern OSStatus mine_vt_compression_state(VTCompressionSessionRef, mine_encode_state *);

typedef struct {
    unsigned count;
    CMSampleBufferRef samples[frames];
} Output;

static void encoded(void *context, void *frame, OSStatus status, VTEncodeInfoFlags flags,
                    CMSampleBufferRef sample) {
    Output *output = context;
    unsigned index = output->count;
    CHECK(!status && sample && !(flags & kVTEncodeInfo_FrameDropped));
    CHECK(index < frames && (uintptr_t)frame == index + 1);
    CHECK(CMSampleBufferGetTotalSampleSize(sample) > 0);
    CHECK(CMTimeCompare(CMSampleBufferGetPresentationTimeStamp(sample), CMTimeMake(index, fps)) == 0);
    CHECK(CMTimeCompare(CMSampleBufferGetDuration(sample), CMTimeMake(1, fps)) == 0);
    output->samples[index] = (CMSampleBufferRef)CFRetain(sample);
    ++output->count;
}

static void writeOutput(const char *path, Output *output) {
    NSURL *url = [NSURL fileURLWithPath:[NSString stringWithUTF8String:path]];
    NSError *error = nil;
    AVAssetWriter *writer = [AVAssetWriter assetWriterWithURL:url fileType:AVFileTypeMPEG4 error:&error];
    CHECK(writer && !error);
    AVAssetWriterInput *input = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo
                         outputSettings:nil sourceFormatHint:CMSampleBufferGetFormatDescription(output->samples[0])];
    CHECK([writer canAddInput:input]);
    [writer addInput:input];
    CHECK([writer startWriting]);
    [writer startSessionAtSourceTime:kCMTimeZero];
    for (unsigned index = 0; index < output->count; ++index) {
        CHECK([input appendSampleBuffer:output->samples[index]]);
        CFRelease(output->samples[index]);
    }
    [input markAsFinished];
    CHECK([writer finishWriting] && writer.status == AVAssetWriterStatusCompleted);
}

int main(int argc, char **argv) {
    CHECK(argc == 4 && (!strcmp(argv[3], "full") || !strcmp(argv[3], "video")));
    @autoreleasepool {
        BOOL full = !strcmp(argv[3], "full");
        OSType pixelFormat = full ? kCVPixelFormatType_420YpCbCr10BiPlanarFullRange
                                 : kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange;
        NSURL *url = [NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[1]]];
        AVURLAsset *asset = [AVURLAsset URLAssetWithURL:url options:nil];
        AVAssetTrack *track = [asset tracksWithMediaType:AVMediaTypeVideo].firstObject;
        NSError *error = nil;
        AVAssetReader *reader = [AVAssetReader assetReaderWithAsset:asset error:&error];
        AVAssetReaderTrackOutput *input = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:track
            outputSettings:@{(id)kCVPixelBufferPixelFormatTypeKey: @(pixelFormat),
                             (id)kCVPixelBufferMetalCompatibilityKey: @YES}];
        CHECK(track && reader && !error && [reader canAddOutput:input]);
        input.alwaysCopiesSampleData = NO;
        [reader addOutput:input];
        uint64_t initialReceived = 0, finalReceived = 0, initialDownloads = 0, finalDownloads = 0;
        mine_decode_transfer_stats(&initialReceived, &initialDownloads, NULL, NULL, NULL);
        CHECK([reader startReading]);

        NSDictionary *attributes = @{(id)kCVPixelBufferPixelFormatTypeKey: @(pixelFormat),
                                     (id)kCVPixelBufferWidthKey: @(width), (id)kCVPixelBufferHeightKey: @(height)};
        NSDictionary *encoderSpecification = @{
            (id)kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder: @YES};
        Output output = {0};
        VTCompressionSessionRef encoder = NULL;
        CHECK(!VTCompressionSessionCreate(NULL, width, height, kCMVideoCodecType_HEVC,
                (CFDictionaryRef)encoderSpecification, (CFDictionaryRef)attributes, NULL, encoded, &output, &encoder));
        NSDictionary *properties = @{
            (id)kVTCompressionPropertyKey_ProfileLevel: (id)kVTProfileLevel_HEVC_Main10_AutoLevel,
            (id)kVTCompressionPropertyKey_AllowFrameReordering: @NO,
            (id)kVTCompressionPropertyKey_Quality: @1,
            (id)kVTCompressionPropertyKey_ExpectedFrameRate: @(fps),
            (id)kVTCompressionPropertyKey_ColorPrimaries: (id)kCVImageBufferColorPrimaries_ITU_R_2020,
            (id)kVTCompressionPropertyKey_TransferFunction: (id)kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ,
            (id)kVTCompressionPropertyKey_YCbCrMatrix: (id)kCVImageBufferYCbCrMatrix_ITU_R_2020};
        CHECK(!VTSessionSetProperties((VTSessionRef)encoder, (CFDictionaryRef)properties));

        unsigned submitted = 0;
        CMSampleBufferRef sample = NULL;
        while ((sample = [input copyNextSampleBuffer])) {
            CVPixelBufferRef surface = CMSampleBufferGetImageBuffer(sample);
            CMTime pts = CMSampleBufferGetPresentationTimeStamp(sample);
            CMTime duration = CMSampleBufferGetDuration(sample);
            CHECK(submitted < frames && surface && CVPixelBufferGetPixelFormatType(surface) == pixelFormat);
            CHECK(CVPixelBufferGetWidth(surface) == width && CVPixelBufferGetHeight(surface) == height);
            CHECK(CVPixelBufferGetPlaneCount(surface) == 2);
            CHECK(CMTimeCompare(pts, CMTimeMake(submitted, fps)) == 0);
            CHECK(!VTCompressionSessionEncodeFrame(encoder, surface, pts, duration, NULL,
                                                   (void *)(uintptr_t)(submitted + 1), NULL));
            ++submitted;
            CFRelease(sample);
        }
        CHECK(reader.status == AVAssetReaderStatusCompleted && submitted == frames);
        CHECK(!VTCompressionSessionCompleteFrames(encoder, kCMTimeInvalid));
        mine_encode_state state = {.size = sizeof(state)};
        CHECK(!mine_vt_compression_state(encoder, &state));
        mine_decode_transfer_stats(&finalReceived, &finalDownloads, NULL, NULL, NULL);
        CHECK(output.count == submitted && state.backend == MINE_ENCODE_BACKEND_NVENC &&
              state.accepted == submitted && state.gpu_frames == submitted && state.cpu_frames == 0 &&
              state.uploads == 0 && state.shared_host_frames == 0 && finalDownloads == initialDownloads &&
              finalReceived - initialReceived == submitted);
        VTCompressionSessionInvalidate(encoder);
        CFRelease(encoder);
        writeOutput(argv[2], &output);
        printf("NVIDIA Main10 direct transcode: %u GPU frames, zero CPU downloads or uploads\n", submitted);
    }
    return 0;
}
