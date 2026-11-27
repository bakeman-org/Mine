// SPDX-License-Identifier: MIT
#import <AVFoundation/AVFoundation.h>
#include <stdio.h>
#include <string.h>

enum { width = 128, height = 80, frames = 8, fps = 24 };
#define CHECK(test) do { if (!(test)) { \
    fprintf(stderr, "ProRes line %d: %s\n", __LINE__, #test); return 1; \
} } while (0)

static BOOL formatMatches(CMFormatDescriptionRef format, OSType codec) {
    if (!format || CMFormatDescriptionGetMediaSubType(format) != codec) return NO;
    CMVideoDimensions size = CMVideoFormatDescriptionGetDimensions(format);
    return size.width == width && size.height == height &&
        CFEqual(CMFormatDescriptionGetExtension(format, kCMFormatDescriptionExtension_ColorPrimaries),
                kCVImageBufferColorPrimaries_ITU_R_709_2) &&
        CFEqual(CMFormatDescriptionGetExtension(format, kCMFormatDescriptionExtension_TransferFunction),
                kCVImageBufferTransferFunction_ITU_R_709_2) &&
        CFEqual(CMFormatDescriptionGetExtension(format, kCMFormatDescriptionExtension_YCbCrMatrix),
                kCVImageBufferYCbCrMatrix_ITU_R_709_2);
}

static BOOL writeRows(const uint8_t *data, size_t stride, size_t bytes) {
    if (!data || stride < bytes) return NO;
    for (unsigned row = 0; row < height; ++row)
        if (fwrite(data + row * stride, 1, bytes, stdout) != bytes) return NO;
    return YES;
}

static BOOL writerOK(BOOL result, AVAssetWriter *writer, const char *operation) {
    if (!result) fprintf(stderr, "ProRes writer %s: %s\n", operation,
                         writer.error.description.UTF8String ?: "<no error>");
    return result;
}

static AVAssetWriterInputPixelBufferAdaptor *startRawWriter(AVAssetWriter *writer) {
    NSDictionary *settings = @{
        AVVideoCodecKey: AVVideoCodecTypeAppleProRes422HQ,
        AVVideoWidthKey: @(width), AVVideoHeightKey: @(height),
        AVVideoCompressionPropertiesKey: @{AVVideoExpectedSourceFrameRateKey: @(fps)},
        AVVideoColorPropertiesKey: @{
            AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
            AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
            AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
        },
    };
    AVAssetWriterInput *input = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo
                                                   outputSettings:settings];
    if (!input || !writerOK([writer canAddInput:input], writer, "validate raw x422 input")) return nil;
    AVAssetWriterInputPixelBufferAdaptor *adaptor =
        [AVAssetWriterInputPixelBufferAdaptor assetWriterInputPixelBufferAdaptorWithAssetWriterInput:input
            sourcePixelBufferAttributes:@{
                (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange),
                (id)kCVPixelBufferWidthKey: @(width), (id)kCVPixelBufferHeightKey: @(height),
            }];
    if (!adaptor) return nil;
    input.mediaTimeScale = 24000;
    [writer addInput:input];
    if (!writerOK([writer startWriting], writer, "start raw encoding")) return nil;
    [writer startSessionAtSourceTime:kCMTimeZero];
    return adaptor;
}

static int decode(AVAsset *asset, AVAssetTrack *track, BOOL alpha, const char *rawPath) {
    NSError *error = nil;
    const OSType pixels = alpha ? kCVPixelFormatType_32BGRA : kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange;
    NSDictionary *settings = @{(id)kCVPixelBufferPixelFormatTypeKey: @(pixels)};
    AVAssetReader *reader = [AVAssetReader assetReaderWithAsset:asset error:&error];
    AVAssetReaderTrackOutput *output = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:track
                                                                                 outputSettings:settings];
    CHECK(reader && !error && [reader canAddOutput:output]);
    [reader addOutput:output];
    if (![reader startReading]) {
        fprintf(stderr, "start reading ProRes: %s\n", reader.error.description.UTF8String);
        return 1;
    }
    AVAssetWriter *rawWriter = nil;
    AVAssetWriterInputPixelBufferAdaptor *adaptor = nil;
    if (rawPath) {
        NSURL *url = [NSURL fileURLWithPath:[NSString stringWithUTF8String:rawPath]];
        rawWriter = [AVAssetWriter assetWriterWithURL:url fileType:AVFileTypeQuickTimeMovie error:&error];
        CHECK(rawWriter && !error && (adaptor = startRawWriter(rawWriter)));
    }
    unsigned index = 0;
    for (CMSampleBufferRef sample; (sample = [output copyNextSampleBuffer]); ++index) {
        CHECK(index < frames && CMSampleBufferGetNumSamples(sample) == 1);
        CHECK(CMTimeCompare(CMSampleBufferGetPresentationTimeStamp(sample), CMTimeMake(index, fps)) == 0);
        CHECK(CMTimeCompare(CMSampleBufferGetDuration(sample), CMTimeMake(1, fps)) == 0);
        CVPixelBufferRef image = CMSampleBufferGetImageBuffer(sample);
        CMFormatDescriptionRef format = CMSampleBufferGetFormatDescription(sample);
        CHECK(image && CVPixelBufferGetPixelFormatType(image) == pixels);
        CHECK(CVPixelBufferGetWidth(image) == width && CVPixelBufferGetHeight(image) == height);
        CHECK(format && CMVideoFormatDescriptionMatchesImageBuffer(format, image));
        CHECK(!CVPixelBufferLockBaseAddress(image, kCVPixelBufferLock_ReadOnly));
        if (alpha) {
            CHECK(CVPixelBufferGetPlaneCount(image) == 0);
            CHECK(writeRows(CVPixelBufferGetBaseAddress(image), CVPixelBufferGetBytesPerRow(image), 4 * width));
        } else {
            CHECK(formatMatches(format, pixels));
            CHECK(CFEqual(CVBufferGetAttachment(image, kCVImageBufferColorPrimariesKey, NULL),
                          kCVImageBufferColorPrimaries_ITU_R_709_2));
            CHECK(CFEqual(CVBufferGetAttachment(image, kCVImageBufferTransferFunctionKey, NULL),
                          kCVImageBufferTransferFunction_ITU_R_709_2));
            CHECK(CFEqual(CVBufferGetAttachment(image, kCVImageBufferYCbCrMatrixKey, NULL),
                          kCVImageBufferYCbCrMatrix_ITU_R_709_2));
            CHECK(CFEqual(CVBufferGetAttachment(image, kCMFormatDescriptionExtension_FullRangeVideo, NULL),
                          kCFBooleanFalse));
            CHECK(CVPixelBufferGetPlaneCount(image) == 2);
            for (unsigned plane = 0; plane < 2; ++plane) {
                CHECK(CVPixelBufferGetWidthOfPlane(image, plane) == (plane ? width / 2 : width));
                CHECK(CVPixelBufferGetHeightOfPlane(image, plane) == height);
                CHECK(writeRows(CVPixelBufferGetBaseAddressOfPlane(image, plane),
                                CVPixelBufferGetBytesPerRowOfPlane(image, plane), 2 * width));
            }
        }
        CHECK(!CVPixelBufferUnlockBaseAddress(image, kCVPixelBufferLock_ReadOnly));
        if (adaptor)
            CHECK(adaptor.assetWriterInput.readyForMoreMediaData &&
                  writerOK([adaptor appendPixelBuffer:image
                                  withPresentationTime:CMSampleBufferGetPresentationTimeStamp(sample)],
                           rawWriter, "append x422 image"));
        CFRelease(sample);
    }
    if (index != frames || reader.status != AVAssetReaderStatusCompleted) {
        fprintf(stderr, "ProRes reader stopped after %u frames with status %ld: %s\n",
                index, (long)reader.status, reader.error.description.UTF8String ?: "<no error>");
        return 1;
    }
    if (adaptor) {
        [adaptor.assetWriterInput markAsFinished];
        CHECK(writerOK([rawWriter finishWriting] && rawWriter.status == AVAssetWriterStatusCompleted,
                       rawWriter, "finish raw 422 HQ"));
    }
    return 0;
}

static int remux(AVAsset *asset, AVAssetTrack *track, OSType codec, const char *path) {
    AVSampleCursor *cursor = [track makeSampleCursorAtFirstSampleInDecodeOrder];
    AVSampleBufferGenerator *generator = [[AVSampleBufferGenerator alloc] initWithAsset:asset timebase:NULL];
    CHECK(cursor && generator);
    NSError *error = nil;
    NSURL *url = [NSURL fileURLWithPath:[NSString stringWithUTF8String:path]];
    AVAssetWriter *writer = [AVAssetWriter assetWriterWithURL:url fileType:AVFileTypeQuickTimeMovie error:&error];
    CHECK(writer && !error);
    AVAssetWriterInput *input = nil;
    for (unsigned index = 0; index < frames; ++index) {
        AVSampleBufferRequest *request = [[AVSampleBufferRequest alloc] initWithStartCursor:cursor];
        CMSampleBufferRef sample = [generator createSampleBufferForRequest:request error:&error];
        [request release];
        CHECK(sample && !error && CMSampleBufferDataIsReady(sample) && CMSampleBufferGetNumSamples(sample) == 1);
        CHECK(!CMSampleBufferGetImageBuffer(sample) && CMSampleBufferGetDataBuffer(sample));
        CHECK(CMSampleBufferGetSampleSize(sample, 0) > 0);
        CHECK(CMTimeCompare(CMSampleBufferGetPresentationTimeStamp(sample), CMTimeMake(index, fps)) == 0);
        CHECK(CMTimeCompare(CMSampleBufferGetDecodeTimeStamp(sample), CMTimeMake(index, fps)) == 0);
        CHECK(CMTimeCompare(CMSampleBufferGetDuration(sample), CMTimeMake(1, fps)) == 0);
        CMFormatDescriptionRef format = CMSampleBufferGetFormatDescription(sample);
        CHECK(formatMatches(format, codec));
        if (!input) {
            input = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo
                                                       outputSettings:nil sourceFormatHint:format];
            CHECK(input && !input.outputSettings && input.sourceFormatHint &&
                  writerOK([writer canAddInput:input], writer, "validate source hint"));
            input.mediaTimeScale = 24000;
            [writer addInput:input];
            CHECK(writerOK([writer startWriting], writer, "start"));
            [writer startSessionAtSourceTime:kCMTimeZero];
        }
        CHECK(input.readyForMoreMediaData && writerOK([input appendSampleBuffer:sample], writer, "append"));
        CFRelease(sample);
        CHECK([cursor stepInDecodeOrderByCount:1] == (index + 1 < frames ? 1 : 0));
    }
    [input markAsFinished];
    CHECK(writerOK([writer finishWriting] && writer.status == AVAssetWriterStatusCompleted, writer, "finish"));
    [generator release];
    return 0;
}

int main(int argc, char **argv) {
    if ((argc != 4 && argc != 5) || (strcmp(argv[2], "apch") && strcmp(argv[2], "ap4h"))) return 2;
    @autoreleasepool {
        BOOL alpha = !strcmp(argv[2], "ap4h");
        if (alpha && argc == 5) return 2;
        OSType codec = alpha ? kCMVideoCodecType_AppleProRes4444 : kCMVideoCodecType_AppleProRes422HQ;
        NSURL *url = [NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[1]]];
        AVURLAsset *asset = [AVURLAsset URLAssetWithURL:url options:nil];
        AVAssetTrack *track = [asset tracksWithMediaType:AVMediaTypeVideo].firstObject;
        CHECK(track && formatMatches((CMFormatDescriptionRef)track.formatDescriptions.firstObject, codec));
        if (decode(asset, track, alpha, argc == 5 ? argv[4] : NULL)) return 1;
        return remux(asset, track, codec, argv[3]);
    }
}
