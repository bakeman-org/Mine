// SPDX-License-Identifier: MIT
#import <AVFoundation/AVFoundation.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>

enum { frames = 4, fps = 24 };

#define CHECK(test) do { if (!(test)) { \
    fprintf(stderr, "ProRes alpha line %d (%s): %s\n", __LINE__, #test, \
            writer.error.description.UTF8String ?: "<no writer error>"); \
    return 1; \
} } while (0)

#include "prores_4444_fixture.h"

int main(int argc, char **argv) {
    if (argc != 3 || (strcmp(argv[1], "bgra") && strcmp(argv[1], "y416") &&
                      strcmp(argv[1], "y416-4444") && strcmp(argv[1], "guarded"))) return 2;
    @autoreleasepool {
        BOOL xq = !strcmp(argv[1], "y416");
        BOOL packed = xq || !strcmp(argv[1], "y416-4444");
        BOOL guarded = !strcmp(argv[1], "guarded");
        unsigned width = guarded ? 15 : 127, height = guarded ? 3 : 79;
        OSType pixels = packed ? kCVPixelFormatType_4444AYpCbCr16 : kCVPixelFormatType_32BGRA;
        NSURL *url = [NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[2]]];
        NSError *error = nil;
        AVAssetWriter *writer = [AVAssetWriter assetWriterWithURL:url fileType:AVFileTypeQuickTimeMovie error:&error];
        CHECK(writer && !error);
        NSDictionary *settings = @{
            AVVideoCodecKey: xq ? AVVideoCodecTypeAppleProRes4444XQ : AVVideoCodecTypeAppleProRes4444,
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
        CHECK(input && [writer canAddInput:input]);
        input.mediaTimeScale = 24000;
        AVAssetWriterInputPixelBufferAdaptor *adaptor =
            [AVAssetWriterInputPixelBufferAdaptor assetWriterInputPixelBufferAdaptorWithAssetWriterInput:input
                sourcePixelBufferAttributes:@{
                    (id)kCVPixelBufferPixelFormatTypeKey: @(pixels),
                    (id)kCVPixelBufferWidthKey: @(width), (id)kCVPixelBufferHeightKey: @(height),
                }];
        CHECK(adaptor);
        [writer addInput:input];
        CHECK([writer startWriting]);
        [writer startSessionAtSourceTime:kCMTimeZero];
        CVPixelBufferRef image = NULL;
        void *mapping = NULL;
        size_t pageSize = 0;
        if (guarded) {
            pageSize = (size_t)getpagesize();
            size_t bytes = (size_t)width * height * 4;
            CHECK(pageSize >= bytes);
            mapping = mmap(NULL, 2 * pageSize, PROT_READ | PROT_WRITE, MAP_ANONYMOUS | MAP_PRIVATE, -1, 0);
            CHECK(mapping != MAP_FAILED && !mprotect((uint8_t *)mapping + pageSize, pageSize, PROT_NONE));
            CHECK(!CVPixelBufferCreateWithBytes(NULL, width, height, pixels, (uint8_t *)mapping + pageSize - bytes,
                                                4 * width, NULL, NULL, NULL, &image));
        } else {
            CHECK(!CVPixelBufferCreate(NULL, width, height, pixels, NULL, &image));
        }
        CHECK(image && !CVPixelBufferIsPlanar(image) &&
              CVPixelBufferGetBytesPerRow(image) >= (size_t)width * (packed ? 8 : 4));
        for (unsigned frame = 0; frame < frames; ++frame) {
            CHECK(!CVPixelBufferLockBaseAddress(image, 0) && CVPixelBufferGetBaseAddress(image));
            fillProRes4444Source(image, frame, packed, width, height);
            CHECK(!CVPixelBufferUnlockBaseAddress(image, 0));
            CHECK(input.readyForMoreMediaData &&
                  [adaptor appendPixelBuffer:image withPresentationTime:CMTimeMake(frame, fps)]);
        }
        CVPixelBufferRelease(image);
        if (guarded) CHECK(!munmap(mapping, 2 * pageSize));
        [input markAsFinished];
        CHECK([writer finishWriting] && writer.status == AVAssetWriterStatusCompleted);
    }
    return 0;
}
