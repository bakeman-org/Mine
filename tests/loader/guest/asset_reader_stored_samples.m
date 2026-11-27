// SPDX-License-Identifier: MIT
#import <AVFoundation/AVFoundation.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define CHECK(test) do { if (!(test)) { \
    fprintf(stderr, "Stored samples line %d (%s): %s\n", __LINE__, #test, \
            reader.error.description.UTF8String ?: "<no reader error>"); \
    return 1; \
} } while (0)

int main(int argc, char **argv) {
    if (argc != 5 || (strcmp(argv[2], "video") && strcmp(argv[2], "audio")) ||
        (strcmp(argv[3], "all") && strcmp(argv[3], "ranges"))) return 2;
    @autoreleasepool {
        BOOL video = !strcmp(argv[2], "video");
        BOOL ranges = !strcmp(argv[3], "ranges");
        AVAssetReader *reader = nil;
        NSURL *url = [NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[1]]];
        AVURLAsset *asset = [AVURLAsset URLAssetWithURL:url options:nil];
        AVAssetTrack *track = [asset tracksWithMediaType:video ? AVMediaTypeVideo : AVMediaTypeAudio].firstObject;
        NSError *error = nil;
        reader = [AVAssetReader assetReaderWithAsset:asset error:&error];
        CHECK(reader && track && !error);
        AVAssetReaderTrackOutput *output = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:track
                                                                                    outputSettings:nil];
        CHECK(output && !output.outputSettings && [reader canAddOutput:output]);
        output.alwaysCopiesSampleData = NO;
        if (ranges) {
            output.supportsRandomAccess = YES;
            reader.timeRange = CMTimeRangeMake(kCMTimeZero, kCMTimeZero);
        }
        [reader addOutput:output];
        CHECK([reader startReading]);
        if (ranges) {
            CHECK(![output copyNextSampleBuffer] && reader.status == AVAssetReaderStatusReading);
            NSValue *early = [NSValue valueWithCMTimeRange:CMTimeRangeMake(kCMTimeZero, CMTimeMake(3, 15))];
            NSValue *overlap = [NSValue valueWithCMTimeRange:CMTimeRangeMake(CMTimeMake(2, 15), CMTimeMake(3, 15))];
            NSValue *late = [NSValue valueWithCMTimeRange:CMTimeRangeMake(CMTimeMake(4, 15), CMTimeMake(4, 15))];
            for (NSArray *invalid in @[@[late, early], @[early, overlap]]) {
                BOOL rejected = NO;
                @try { [output resetForReadingTimeRanges:invalid]; }
                @catch (NSException *exception) { rejected = YES; }
                CHECK(rejected && reader.status == AVAssetReaderStatusReading);
            }
            [output resetForReadingTimeRanges:@[early, late]];
            BOOL rejected = NO;
            @try { [output resetForReadingTimeRanges:@[early]]; }
            @catch (NSException *exception) { rejected = YES; }
            CHECK(rejected && reader.status == AVAssetReaderStatusReading);
        }
        FILE *payload = fopen(argv[4], "wb");
        CHECK(payload);
        unsigned count = 0;
        CMSampleBufferRef first = NULL;
        uint8_t firstByte = 0;
        for (CMSampleBufferRef sample; (sample = [output copyNextSampleBuffer]); ++count) {
            CHECK(count < 100 && CMSampleBufferDataIsReady(sample) && !CMSampleBufferGetImageBuffer(sample));
            CHECK(CMSampleBufferGetNumSamples(sample) == 1);
            CMFormatDescriptionRef format = CMSampleBufferGetFormatDescription(sample);
            CHECK(format && CMFormatDescriptionGetMediaSubType(format) == (video ? 'avc1' : 'aac '));
            if (video && !count) {
                CFDictionaryRef atoms = (CFDictionaryRef)CMFormatDescriptionGetExtension(
                    format, kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms);
                CHECK(atoms && CFDictionaryGetValue(atoms, CFSTR("avcC")));
                CFDataRef color = (CFDataRef)CFDictionaryGetValue(atoms, CFSTR("colr"));
                const uint8_t expected[] = {'n', 'c', 'l', 'x', 0, 12, 0, 14, 0, 5, 0};
                if (!color || CFDataGetLength(color) != sizeof(expected) ||
                    memcmp(CFDataGetBytePtr(color), expected, sizeof(expected))) {
                    if (color) {
                        fputs("CICP atom", stderr);
                        for (CFIndex i = 0; i < CFDataGetLength(color); ++i)
                            fprintf(stderr, " %02x", CFDataGetBytePtr(color)[i]);
                        fputc('\n', stderr);
                    }
                    CHECK(NO);
                }
            }
            CMBlockBufferRef bytes = CMSampleBufferGetDataBuffer(sample);
            size_t size = CMSampleBufferGetSampleSize(sample, 0);
            CHECK(bytes && size && CMBlockBufferGetDataLength(bytes) == size);
            uint8_t *copy = malloc(size);
            CHECK(copy && !CMBlockBufferCopyDataBytes(bytes, 0, size, copy));
            CHECK(fwrite(copy, 1, size, payload) == size);
            if (!count) {
                first = (CMSampleBufferRef)CFRetain(sample);
                firstByte = copy[0];
            }
            free(copy);
            CFArrayRef attachments = CMSampleBufferGetSampleAttachmentsArray(sample, NO);
            CHECK(attachments && CFArrayGetCount(attachments) == 1);
            CFDictionaryRef flags = (CFDictionaryRef)CFArrayGetValueAtIndex(attachments, 0);
            BOOL key = ![(NSNumber *)CFDictionaryGetValue(flags, kCMSampleAttachmentKey_NotSync) boolValue];
            CMTime pts = CMSampleBufferGetPresentationTimeStamp(sample);
            CMTime dts = CMSampleBufferGetDecodeTimeStamp(sample);
            CMTime duration = CMSampleBufferGetDuration(sample);
            CHECK(pts.timescale > 0 && dts.timescale > 0 && duration.timescale > 0);
            printf("%zu %lld %d %lld %d %lld %d %d\n", size,
                   (long long)pts.value, pts.timescale, (long long)dts.value, dts.timescale,
                   (long long)duration.value, duration.timescale, key);
            CFRelease(sample);
        }
        CHECK(count && !fclose(payload));
        if (ranges) {
            CHECK(reader.status == AVAssetReaderStatusReading);
            [output markConfigurationAsFinal];
        }
        CHECK(reader.status == AVAssetReaderStatusCompleted && !reader.error && ![output copyNextSampleBuffer]);
        uint8_t retainedByte = 0;
        CHECK(first && CMSampleBufferDataIsReady(first) &&
              !CMBlockBufferCopyDataBytes(CMSampleBufferGetDataBuffer(first), 0, 1, &retainedByte) &&
              firstByte == retainedByte);
        CFRelease(first);
    }
    return 0;
}
