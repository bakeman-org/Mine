// SPDX-License-Identifier: MIT
#import <AVFoundation/AVFoundation.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define CHECK(test) do { if (!(test)) { \
    fprintf(stderr, "ProRes depth line %d (%s): %s\n", __LINE__, #test, \
            reader.error.description.UTF8String ?: "<no reader error>"); \
    return 1; \
} } while (0)

static uint64_t pixelHash(const uint8_t *base, size_t stride, size_t bytes, size_t height) {
    uint64_t hash = UINT64_C(14695981039346656037);
    for (size_t y = 0; y < height; ++y) {
        for (size_t x = 0; x < bytes; ++x) {
            hash ^= base[y * stride + x];
            hash *= UINT64_C(1099511628211);
        }
    }
    return hash;
}

static BOOL matchesColor(CMFormatDescriptionRef format) {
    return CFEqual(CMFormatDescriptionGetExtension(format, kCMFormatDescriptionExtension_ColorPrimaries),
                   kCVImageBufferColorPrimaries_ITU_R_709_2) &&
        CFEqual(CMFormatDescriptionGetExtension(format, kCMFormatDescriptionExtension_TransferFunction),
                kCVImageBufferTransferFunction_ITU_R_709_2) &&
        CFEqual(CMFormatDescriptionGetExtension(format, kCMFormatDescriptionExtension_YCbCrMatrix),
                kCVImageBufferYCbCrMatrix_ITU_R_709_2);
}

int main(int argc, char **argv) {
    if (argc != 8 || (strcmp(argv[2], "y416") && strcmp(argv[2], "v216")) ||
        (strcmp(argv[7], "full") && strcmp(argv[7], "range"))) return 2;
    @autoreleasepool {
        BOOL alphaLayout = !strcmp(argv[2], "y416");
        BOOL partial = !strcmp(argv[7], "range");
        OSType pixels = alphaLayout ? kCVPixelFormatType_4444AYpCbCr16 : kCVPixelFormatType_422YpCbCr16;
        unsigned width = (unsigned)strtoul(argv[3], NULL, 10);
        unsigned height = (unsigned)strtoul(argv[4], NULL, 10);
        unsigned frames = (unsigned)strtoul(argv[5], NULL, 10);
        unsigned depth = (unsigned)strtoul(argv[6], NULL, 10);
        if (!width || !height || frames != 4 || (depth != 24 && depth != 32)) return 2;
        size_t rowBytes = 8 * (alphaLayout ? width : (width + 1) / 2);
        NSURL *url = [NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[1]]];
        AVURLAsset *asset = [AVURLAsset URLAssetWithURL:url options:nil];
        AVAssetTrack *track = [asset tracksWithMediaType:AVMediaTypeVideo].firstObject;
        NSError *error = nil;
        AVAssetReader *reader = [[AVAssetReader alloc] initWithAsset:asset error:&error];
        CHECK(reader && track && !error);
        CFDictionaryRef pixelDescription = CVPixelFormatDescriptionCreateWithPixelFormatType(NULL, pixels);
        CHECK(pixelDescription);
        NSDictionary *properties = (NSDictionary *)pixelDescription;
        CHECK([properties[(id)kCVPixelFormatContainsYCbCr] boolValue] &&
              [properties[(id)kCVPixelFormatContainsAlpha] boolValue] == alphaLayout &&
              [properties[(id)kCVPixelFormatBlockWidth] unsignedIntValue] == (alphaLayout ? 1 : 2) &&
              [properties[(id)kCVPixelFormatBitsPerBlock] unsignedIntValue] == 64);
        const uint8_t y416Black[] = {255, 255, 0, 16, 0, 128, 0, 128};
        const uint8_t v216Black[] = {0, 128, 0, 16, 0, 128, 0, 16};
        NSData *black = properties[(id)kCVPixelFormatBlackBlock];
        CHECK(black.length == 8 && !memcmp(black.bytes, alphaLayout ? y416Black : v216Black, 8));
        CFRelease(pixelDescription);
        CMFormatDescriptionRef source = (CMFormatDescriptionRef)track.formatDescriptions.firstObject;
        CHECK(source && matchesColor(source));
        NSNumber *sourceDepth = (NSNumber *)CMFormatDescriptionGetExtension(source, kCMFormatDescriptionExtension_Depth);
        CHECK(sourceDepth.unsignedIntValue == depth);
        CMVideoDimensions sourceSize = CMVideoFormatDescriptionGetDimensions(source);
        CHECK(sourceSize.width == (int)width && sourceSize.height == (int)height);
        NSDictionary *settings = @{(id)kCVPixelBufferPixelFormatTypeKey: @(pixels)};
        AVAssetReaderTrackOutput *output = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:track
                                                                                    outputSettings:settings];
        AVAssetReaderTrackOutput *scaled = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:track outputSettings:@{
            (id)kCVPixelBufferPixelFormatTypeKey: @(pixels), (id)kCVPixelBufferWidthKey: @(width / 2),
        }];
        CHECK(output && [reader canAddOutput:output] && ![reader canAddOutput:scaled]);
        if (partial) reader.timeRange = CMTimeRangeMake(CMTimeMake(1, 24), CMTimeMake(2, 24));
        output.alwaysCopiesSampleData = NO;
        [reader addOutput:output];
        CHECK([reader startReading]);

        unsigned count = 0;
        CVPixelBufferRef retained = NULL;
        uint64_t firstHash = 0;
        for (CMSampleBufferRef sample; (sample = [output copyNextSampleBuffer]); ++count) {
            CHECK(count < (partial ? 2 : frames) && CMSampleBufferDataIsReady(sample));
            CHECK(CMTimeCompare(CMSampleBufferGetPresentationTimeStamp(sample),
                                CMTimeMake(count + (partial ? 1 : 0), 24)) == 0);
            CHECK(CMTimeCompare(CMSampleBufferGetDuration(sample), CMTimeMake(1, 24)) == 0);
            CVPixelBufferRef image = CMSampleBufferGetImageBuffer(sample);
            CMFormatDescriptionRef delivered = CMSampleBufferGetFormatDescription(sample);
            CHECK(image && CVPixelBufferGetPixelFormatType(image) == pixels && !CVPixelBufferIsPlanar(image));
            CHECK(CVPixelBufferGetWidth(image) == width && CVPixelBufferGetHeight(image) == height);
            CHECK(delivered && CMVideoFormatDescriptionMatchesImageBuffer(delivered, image) &&
                  matchesColor(delivered));
            CHECK(CFEqual(CVBufferGetAttachment(image, kCMFormatDescriptionExtension_FullRangeVideo, NULL),
                          kCFBooleanFalse));
            CHECK(!CVPixelBufferLockBaseAddress(image, kCVPixelBufferLock_ReadOnly));
            const uint8_t *base = CVPixelBufferGetBaseAddress(image);
            size_t stride = CVPixelBufferGetBytesPerRow(image);
            CHECK(base && stride >= rowBytes && CVPixelBufferGetDataSize(image) >= stride * height);
            for (size_t row = 0; row < height; ++row)
                CHECK(fwrite(base + row * stride, 1, rowBytes, stdout) == rowBytes);
            if (!count) {
                retained = CVPixelBufferRetain(image);
                firstHash = pixelHash(base, stride, rowBytes, height);
            }
            CHECK(!CVPixelBufferUnlockBaseAddress(image, kCVPixelBufferLock_ReadOnly));
            CFRelease(sample);
        }
        CHECK(count == (partial ? 2 : frames) && reader.status == AVAssetReaderStatusCompleted);
        [reader release];
        reader = nil;
        CHECK(retained && !CVPixelBufferLockBaseAddress(retained, kCVPixelBufferLock_ReadOnly));
        const uint8_t *base = CVPixelBufferGetBaseAddress(retained);
        CHECK(base && firstHash == pixelHash(base, CVPixelBufferGetBytesPerRow(retained), rowBytes, height));
        CHECK(!CVPixelBufferUnlockBaseAddress(retained, kCVPixelBufferLock_ReadOnly));
        CVPixelBufferRelease(retained);
    }
    return 0;
}
