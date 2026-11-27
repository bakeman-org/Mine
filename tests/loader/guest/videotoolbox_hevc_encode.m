// SPDX-License-Identifier: MIT
#import <AVFoundation/AVFoundation.h>
#import <IOSurface/IOSurface.h>
#import <VideoToolbox/VideoToolbox.h>
#include <mine/encode_abi.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum { width = 320, height = 192, frames = 12, fps = 30, forcedKeyFrame = 6 };
static const uint8_t hdrMastering[] = {
    0x33,0xc2,0x86,0xc4,0x1d,0x4c,0x0b,0xb8,0x84,0xd0,0x3e,0x80,
    0x3d,0x13,0x40,0x42,0x00,0x98,0x96,0x80,0x00,0x00,0x00,0x32
};
static const uint8_t hdrLight[] = {0x01,0x90,0x00,0x64};

#define CHECK(condition) do { if (!(condition)) { \
    fprintf(stderr, "HEVC encode probe line %d: %s\n", __LINE__, #condition); exit(1); \
} } while (0)

static void checkStatus(OSStatus status, const char *operation) {
    if (status) {
        fprintf(stderr, "%s failed: %d\n", operation, (int)status);
        exit(1);
    }
}

static void checkWriter(BOOL ok, AVAssetWriter *writer, const char *operation) {
    if (!ok) {
        fprintf(stderr, "%s failed, writer status %ld: %s\n", operation, (long)writer.status,
                writer.error ? writer.error.localizedDescription.UTF8String : "no error detail");
        exit(1);
    }
}

typedef struct {
    unsigned count;
    BOOL main10;
    CMSampleBufferRef samples[frames];
    CMTime lastDTS;
} EncodeOutput;

static void verifyPublicHDR(CMFormatDescriptionRef format, BOOL full) {
    CHECK(CFEqual(CMFormatDescriptionGetExtension(format,kCMFormatDescriptionExtension_ColorPrimaries),
                  kCVImageBufferColorPrimaries_ITU_R_2020));
    CHECK(CFEqual(CMFormatDescriptionGetExtension(format,kCMFormatDescriptionExtension_TransferFunction),
                  kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ));
    CHECK(CFEqual(CMFormatDescriptionGetExtension(format,kCMFormatDescriptionExtension_YCbCrMatrix),
                  kCVImageBufferYCbCrMatrix_ITU_R_2020));
    CFTypeRef range = CMFormatDescriptionGetExtension(format,kCMFormatDescriptionExtension_FullRangeVideo);
    CHECK(range && CFGetTypeID(range) == CFBooleanGetTypeID() && CFBooleanGetValue((CFBooleanRef)range) == full);
    NSData *mastering = [NSData dataWithBytes:hdrMastering length:sizeof(hdrMastering)];
    NSData *light = [NSData dataWithBytes:hdrLight length:sizeof(hdrLight)];
    CHECK([(id)CMFormatDescriptionGetExtension(format,kCMFormatDescriptionExtension_MasteringDisplayColorVolume) isEqualToData:mastering]);
    CHECK([(id)CMFormatDescriptionGetExtension(format,kCMFormatDescriptionExtension_ContentLightLevelInfo) isEqualToData:light]);
}

static void verifyHEVCFormat(CMFormatDescriptionRef format, BOOL main10) {
    CHECK(CMFormatDescriptionGetMediaSubType(format) == kCMVideoCodecType_HEVC);
    CMVideoDimensions dimensions = CMVideoFormatDescriptionGetDimensions(format);
    CHECK(dimensions.width == width && dimensions.height == height);

    const uint8_t *parameterSet = NULL;
    size_t length = 0, count = 0;
    int headerLength = 0;
    checkStatus(CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(format, 0, &parameterSet, &length,
                &count, &headerLength), "read first HEVC parameter set");
    CHECK(count >= 3 && headerLength == 4);
    unsigned found = 0;
    for (size_t index = 0; index < count; index++) {
        checkStatus(CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(format, index, &parameterSet,
                    &length, NULL, NULL), "read HEVC parameter set");
        CHECK(parameterSet && length >= 3);
        unsigned type = (parameterSet[0] >> 1) & 63;
        if (type >= 32 && type <= 34) found |= 1u << (type - 32);
    }
    CHECK(found == 7);

    NSDictionary *extensions = (NSDictionary *)CMFormatDescriptionGetExtension(
        format, kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms);
    NSData *configuration = extensions[@"hvcC"];
    CHECK([configuration isKindOfClass:NSData.class] && configuration.length > 23);
    const uint8_t *config = configuration.bytes;
    CHECK(config[0] == 1 && (config[1] & 31) == (main10 ? 2 : 1) && (config[21] & 3) == 3);
    CHECK((config[17] & 7) == (main10 ? 2 : 0) && (config[18] & 7) == (main10 ? 2 : 0));
    if (main10) {
        NSData *color = extensions[@"colr"];
        const uint8_t expected[] = {'n','c','l','x',0,9,0,16,0,9,0};
        CHECK(color.length == sizeof(expected) && !memcmp(color.bytes, expected, sizeof(expected)));
        NSData *mastering = [NSData dataWithBytes:hdrMastering length:sizeof(hdrMastering)];
        NSData *light = [NSData dataWithBytes:hdrLight length:sizeof(hdrLight)];
        CHECK([extensions[@"mdcv"] isEqualToData:mastering] && [extensions[@"clli"] isEqualToData:light]);
        verifyPublicHDR(format, NO);
    }
}

static void compressed(void *context, void *frame, OSStatus status, VTEncodeInfoFlags flags,
                       CMSampleBufferRef sample) {
    EncodeOutput *output = context;
    checkStatus(status, "HEVC output callback");
    CHECK(output && sample && !(flags & kVTEncodeInfo_FrameDropped));
    unsigned index = (unsigned)(uintptr_t)frame - 1;
    CHECK(index < frames && output->count == index && !output->samples[index]);
    CHECK(CMSampleBufferGetNumSamples(sample) == 1);
    CHECK(CMTimeCompare(CMSampleBufferGetPresentationTimeStamp(sample), CMTimeMake(index, fps)) == 0);
    CHECK(CMTimeCompare(CMSampleBufferGetDuration(sample), CMTimeMake(1, fps)) == 0);
    CMTime dts = CMSampleBufferGetDecodeTimeStamp(sample);
    CHECK(CMTIME_IS_VALID(dts) && (!index || CMTimeCompare(dts, output->lastDTS) > 0));
    output->lastDTS = dts;

    CFArrayRef attachments = CMSampleBufferGetSampleAttachmentsArray(sample, 0);
    CHECK(attachments && CFArrayGetCount(attachments) == 1);
    CFDictionaryRef attachment = (CFDictionaryRef)CFArrayGetValueAtIndex(attachments, 0);
    if (index == 0 || index == forcedKeyFrame)
        CHECK(![(id)CFDictionaryGetValue(attachment, kCMSampleAttachmentKey_NotSync) boolValue]);

    CMFormatDescriptionRef format = CMSampleBufferGetFormatDescription(sample);
    CHECK(format);
    if (!index || index == forcedKeyFrame) verifyHEVCFormat(format, output->main10);
    CMBlockBufferRef data = CMSampleBufferGetDataBuffer(sample);
    size_t bytes = CMSampleBufferGetTotalSampleSize(sample);
    CHECK(data && bytes >= 6 && bytes == CMBlockBufferGetDataLength(data));
    output->samples[index] = (CMSampleBufferRef)CFRetain(sample);
    output->count++;
}

static NSDictionary *pixelAttributes(OSType pixelFormat) {
    return @{(id)kCVPixelBufferPixelFormatTypeKey: @(pixelFormat),
             (id)kCVPixelBufferWidthKey: @(width), (id)kCVPixelBufferHeightKey: @(height)};
}

static void verifyTenBitLayout(void) {
    CVPixelBufferRef image = NULL;
    NSDictionary *attributes = @{(id)kCVPixelBufferBytesPerRowAlignmentKey: @1};
    OSType pixelFormat = kCVPixelFormatType_420YpCbCr10BiPlanarFullRange;
    checkStatus(CVPixelBufferCreate(NULL, 5, 3, pixelFormat, (CFDictionaryRef)attributes, &image), "allocate odd P010 frame");
    CHECK(CVPixelBufferGetPlaneCount(image) == 2);
    CHECK(CVPixelBufferGetWidthOfPlane(image, 0) == 5 && CVPixelBufferGetHeightOfPlane(image, 0) == 3);
    CHECK(CVPixelBufferGetWidthOfPlane(image, 1) == 3 && CVPixelBufferGetHeightOfPlane(image, 1) == 2);
    CHECK(CVPixelBufferGetBytesPerRowOfPlane(image, 0) == 12 && CVPixelBufferGetBytesPerRowOfPlane(image, 1) == 12);
    IOSurfaceRef surface = CVPixelBufferGetIOSurface(image);
    CHECK(IOSurfaceGetPixelFormat(surface) == pixelFormat);
    CHECK(IOSurfaceGetBytesPerElementOfPlane(surface, 0) == 2 && IOSurfaceGetBytesPerElementOfPlane(surface, 1) == 4);
    CVPixelBufferRelease(image);
}

static CVPixelBufferRef makeFrame(CVPixelBufferPoolRef pool, unsigned index, BOOL main10) {
    CVPixelBufferRef buffer = NULL;
    CHECK(pool);
    checkStatus(CVPixelBufferPoolCreatePixelBuffer(NULL, pool, &buffer), "allocate source frame");
    checkStatus(CVPixelBufferLockBaseAddress(buffer, 0), "lock source frame");
    CHECK(CVPixelBufferGetPlaneCount(buffer) == 2);
    uint8_t *luma = CVPixelBufferGetBaseAddressOfPlane(buffer, 0);
    uint8_t *chroma = CVPixelBufferGetBaseAddressOfPlane(buffer, 1);
    size_t yStride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0);
    size_t uvStride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 1);
    size_t rowBytes = main10 ? width * 2 : width;
    CHECK(luma && chroma && yStride >= rowBytes && uvStride >= rowBytes);
    for (unsigned y = 0; y < height; y++) {
        for (unsigned x = 0; x < width; x++) {
            unsigned base = 40 + index * 12 + (((x / 32) + (y / 16)) & 1) * 14;
            if (main10) {
                unsigned sample = base * 4 + (x & 3);
                if (x < 64 && y < 64) sample = (40 + index * 12) * 4 + (x < 32 ? 0 : 3);
                ((uint16_t *)(luma + y * yStride))[x] = (uint16_t)(sample << 6);
            } else luma[y * yStride + x] = (uint8_t)base;
        }
    }
    for (unsigned y = 0; y < height / 2; y++) {
        for (unsigned x = 0; x < width; x += 2) {
            unsigned cb = 90 + index * 3, cr = 170 - index * 3;
            if (main10) {
                uint16_t *row = (uint16_t *)(chroma + y * uvStride);
                row[x] = (uint16_t)((cb * 4 + 1) << 6);
                row[x + 1] = (uint16_t)((cr * 4 + 2) << 6);
            } else {
                chroma[y * uvStride + x] = (uint8_t)cb;
                chroma[y * uvStride + x + 1] = (uint8_t)cr;
            }
        }
    }
    checkStatus(CVPixelBufferUnlockBaseAddress(buffer, 0), "unlock source frame");
    return buffer;
}

static AVAssetWriter *newWriter(const char *path, NSString *fileType) {
    NSURL *url = [NSURL fileURLWithPath:[NSString stringWithUTF8String:path]];
    NSError *error = nil;
    AVAssetWriter *writer = [AVAssetWriter assetWriterWithURL:url fileType:fileType error:&error];
    if (!writer) {
        fprintf(stderr, "create %s: %s\n", path, error.localizedDescription.UTF8String ?: "unknown error");
        exit(1);
    }
    return writer;
}

static void startWriter(AVAssetWriter *writer, AVAssetWriterInput *input) {
    checkWriter([writer canAddInput:input], writer, "accept writer input");
    input.mediaTimeScale = 30000;
    [writer addInput:input];
    checkWriter([writer startWriting], writer, "start writer");
    [writer startSessionAtSourceTime:kCMTimeZero];
}

static void finishWriter(AVAssetWriter *writer, AVAssetWriterInput *input) {
    [input markAsFinished];
    checkWriter([writer finishWriting] && writer.status == AVAssetWriterStatusCompleted,
                writer, "finalize writer");
}

extern OSStatus mine_vt_compression_state(VTCompressionSessionRef, mine_encode_state *);

static void transcoded(void *context, void *frame, OSStatus status, VTEncodeInfoFlags flags,
                       CMSampleBufferRef sample) {
    unsigned *count = context;
    checkStatus(status, "re-encode hardware Main10 surface");
    CHECK((uintptr_t)frame == *count + 1 && sample && CMSampleBufferGetTotalSampleSize(sample) > 0);
    (*count)++;
}

static void decodedForTranscode(void *context, void *frame, OSStatus status, VTDecodeInfoFlags flags,
                                CVImageBufferRef image, CMTime pts, CMTime duration) {
    checkStatus(status, "decode Main10 surface for hardware transcode");
    CHECK(image && CVPixelBufferGetPixelFormatType(image) == kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange);
    checkStatus(VTCompressionSessionEncodeFrame(context, image, pts, duration, NULL, frame, NULL),
                "submit decoded P010 surface directly");
}

static void verifyDirectVAAPITranscode(const EncodeOutput *source) {
    CFDictionaryRef attributes = (CFDictionaryRef)pixelAttributes(kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange);
    CFDictionaryRef requiresEncode = (CFDictionaryRef)@{(id)kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder: @YES};
    CFDictionaryRef requiresDecode = (CFDictionaryRef)@{(id)kVTVideoDecoderSpecification_RequireHardwareAcceleratedVideoDecoder: @YES};
    VTCompressionSessionRef encode = NULL;
    unsigned count = 0;
    checkStatus(VTCompressionSessionCreate(NULL, width, height, kCMVideoCodecType_HEVC, requiresEncode,
                attributes, NULL, transcoded, &count, &encode), "create VAAPI P010 transcode encoder");
    VTDecompressionSessionRef decode = NULL;
    VTDecompressionOutputCallbackRecord callback = {decodedForTranscode, encode};
    checkStatus(VTDecompressionSessionCreate(NULL, CMSampleBufferGetFormatDescription(source->samples[0]),
                requiresDecode, attributes, &callback, &decode), "create VAAPI Main10 decoder");
    for (unsigned i = 0; i < frames; ++i)
        checkStatus(VTDecompressionSessionDecodeFrame(decode, source->samples[i],
                    kVTDecodeFrame_EnableTemporalProcessing, (void *)(uintptr_t)(i + 1), NULL), "feed Main10 transcode sample");
    checkStatus(VTDecompressionSessionWaitForAsynchronousFrames(decode), "finish direct P010 decode");
    checkStatus(VTCompressionSessionCompleteFrames(encode, kCMTimeInvalid), "finish direct P010 encode");
    mine_encode_state state = {.size = sizeof(state)};
    checkStatus(mine_vt_compression_state(encode, &state), "verify direct surface use");
    CHECK(count == frames && state.backend == MINE_ENCODE_BACKEND_VAAPI && state.gpu_frames == frames &&
          state.cpu_frames == 0 && state.uploads == 0);
    VTDecompressionSessionInvalidate(decode);
    CFRelease(decode);
    VTCompressionSessionInvalidate(encode);
    CFRelease(encode);
    printf("VAAPI Main10 transcode passed with %u direct P010 frames and zero uploads\n", count);
}

static CMFormatDescriptionRef publicHDRFormat(CMFormatDescriptionRef source) {
    NSDictionary *atoms = (NSDictionary *)CMFormatDescriptionGetExtension(
        source, kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms);
    CHECK(atoms[@"hvcC"]);
    // A format description can carry color and HDR metadata in the public
    // extensions while its only sample-description atom is hvcC.
    NSMutableDictionary *extensions = [NSMutableDictionary dictionaryWithDictionary:
        (NSDictionary *)CMFormatDescriptionGetExtensions(source)];
    extensions[(id)kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms] = @{@"hvcC": atoms[@"hvcC"]};
    CMVideoDimensions size = CMVideoFormatDescriptionGetDimensions(source);
    CMVideoFormatDescriptionRef format = NULL;
    checkStatus(CMVideoFormatDescriptionCreate(NULL, kCMVideoCodecType_HEVC, size.width, size.height,
            (CFDictionaryRef)extensions, &format), "create public-only HDR10 format");
    return format;
}

static CMSampleBufferRef copyCompressedWithFormat(CMSampleBufferRef sample, CMFormatDescriptionRef format) {
    CMSampleTimingInfo timing = {CMSampleBufferGetDuration(sample), CMSampleBufferGetPresentationTimeStamp(sample),
                                 CMSampleBufferGetDecodeTimeStamp(sample)};
    size_t size = CMSampleBufferGetTotalSampleSize(sample);
    CMSampleBufferRef copy = NULL;
    checkStatus(CMSampleBufferCreateReady(NULL, CMSampleBufferGetDataBuffer(sample), format,
        1, 1, &timing, 1, &size, &copy), "reuse the compressed sample with public HDR10 extensions");
    NSArray *original = (NSArray *)CMSampleBufferGetSampleAttachmentsArray(sample, 0);
    NSArray *attachments = (NSArray *)CMSampleBufferGetSampleAttachmentsArray(copy, 1);
    [attachments.firstObject addEntriesFromDictionary:original.firstObject];
    return copy;
}

static void writePassthrough(const char *path, NSString *fileType, const EncodeOutput *output,
                             CMFormatDescriptionRef alternate) {
    AVAssetWriter *writer = newWriter(path, fileType);
    CMFormatDescriptionRef format = alternate ?: CMSampleBufferGetFormatDescription(output->samples[0]);
    AVAssetWriterInput *input = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo
        outputSettings:nil sourceFormatHint:format];
    startWriter(writer, input);
    for (unsigned index = 0; index < output->count; ++index) {
        CMSampleBufferRef sample = alternate ? copyCompressedWithFormat(output->samples[index], format)
                                             : output->samples[index];
        checkWriter(input.readyForMoreMediaData && [input appendSampleBuffer:sample],
                    writer, "append compressed HEVC sample");
        if (alternate) CFRelease(sample);
    }
    finishWriter(writer, input);
}

static void encodePassthrough(const char *path, const char *publicPath, NSString *encoderID, BOOL main10) {
    EncodeOutput output = {.main10 = main10};
    NSDictionary *specification = @{(id)kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder: @YES};
    VTCompressionSessionRef session = NULL;
    OSType pixelFormat = main10 ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange;
    checkStatus(VTCompressionSessionCreate(NULL, width, height, kCMVideoCodecType_HEVC,
                (CFDictionaryRef)specification, (CFDictionaryRef)pixelAttributes(pixelFormat), NULL, compressed,
                &output, &session), "create hardware HEVC session");
    CHECK(session);
    CFStringRef profile = main10 ? kVTProfileLevel_HEVC_Main10_AutoLevel : kVTProfileLevel_HEVC_Main_AutoLevel;
    NSMutableDictionary *properties = [@{
        (id)kVTCompressionPropertyKey_ProfileLevel: (id)profile,
        (id)kVTCompressionPropertyKey_AllowFrameReordering: @NO,
        (id)kVTCompressionPropertyKey_MaxKeyFrameInterval: @60,
        (id)kVTCompressionPropertyKey_ExpectedFrameRate: @(fps),
    } mutableCopy];
    if (main10) {
        CFDictionaryRef supported = NULL;
        checkStatus(VTSessionCopySupportedPropertyDictionary((VTSessionRef)session, &supported), "query Main10 support");
        NSArray *profiles = ((NSDictionary *)supported)[(id)kVTCompressionPropertyKey_ProfileLevel][(id)kVTPropertySupportedValueListKey];
        CHECK([profiles containsObject:(id)profile]);
        CFRelease(supported);
        CHECK(VTSessionSetProperty((VTSessionRef)session,kVTCompressionPropertyKey_MasteringDisplayColorVolume,
              (CFTypeRef)[NSData dataWithBytes:hdrMastering length:sizeof(hdrMastering)-1]) == kVTParameterErr);
        properties[(id)kVTCompressionPropertyKey_MasteringDisplayColorVolume]=[NSData dataWithBytes:hdrMastering length:sizeof(hdrMastering)];
        properties[(id)kVTCompressionPropertyKey_ContentLightLevelInfo]=[NSData dataWithBytes:hdrLight length:sizeof(hdrLight)];
        properties[(id)kVTCompressionPropertyKey_Quality] = @1;
        properties[(id)kVTCompressionPropertyKey_ColorPrimaries] = (id)kCVImageBufferColorPrimaries_ITU_R_2020;
        properties[(id)kVTCompressionPropertyKey_TransferFunction] = (id)kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ;
        properties[(id)kVTCompressionPropertyKey_YCbCrMatrix] = (id)kCVImageBufferYCbCrMatrix_ITU_R_2020;
    } else properties[(id)kVTCompressionPropertyKey_AverageBitRate] = @1000000;
    checkStatus(VTSessionSetProperties((VTSessionRef)session, (CFDictionaryRef)properties), "set HEVC profile and settings");
    [properties release];
    checkStatus(VTCompressionSessionPrepareToEncodeFrames(session), "prepare hardware HEVC session");
    CFTypeRef hardware = NULL, identifier = NULL;
    checkStatus(VTSessionCopyProperty((VTSessionRef)session, kVTCompressionPropertyKey_UsingHardwareAcceleratedVideoEncoder,
                NULL, &hardware), "read hardware encoder status");
    checkStatus(VTSessionCopyProperty((VTSessionRef)session, kVTCompressionPropertyKey_EncoderID,
                NULL, &identifier), "read HEVC encoder ID");
    CHECK(hardware && [(id)hardware boolValue] && [(id)identifier isEqual:encoderID]);
    printf("VideoToolbox hardware encoder %s\n", [(id)identifier UTF8String]);
    CFRelease(hardware);
    CFRelease(identifier);

    for (unsigned index = 0; index < frames; index++) {
        CVPixelBufferRef image = makeFrame(VTCompressionSessionGetPixelBufferPool(session), index, main10);
        CFDictionaryRef options = index == forcedKeyFrame ?
            (CFDictionaryRef)@{(id)kVTEncodeFrameOptionKey_ForceKeyFrame: @YES} : NULL;
        checkStatus(VTCompressionSessionEncodeFrame(session, image, CMTimeMake(index, fps), CMTimeMake(1, fps),
                    options, (void *)(uintptr_t)(index + 1), NULL), "submit HEVC frame");
        CVPixelBufferRelease(image);
    }
    checkStatus(VTCompressionSessionCompleteFrames(session, kCMTimeInvalid), "flush HEVC session");
    CHECK(output.count == frames);
    VTCompressionSessionInvalidate(session);
    CFRelease(session);
    if (main10 && [encoderID hasSuffix:@".vaapi"] && getenv("MINE_TEST_MAIN10_VA_TRANSCODE"))
        verifyDirectVAAPITranscode(&output);

    writePassthrough(path, AVFileTypeQuickTimeMovie, &output, NULL);
    if (publicPath) {
        CMFormatDescriptionRef format = publicHDRFormat(CMSampleBufferGetFormatDescription(output.samples[0]));
        writePassthrough(publicPath, AVFileTypeMPEG4, &output, format);
        CFRelease(format);
    }
    for (unsigned index = 0; index < output.count; ++index) CFRelease(output.samples[index]);
}

static void encodeRaw(const char *path, BOOL main10) {
    AVAssetWriter *writer = newWriter(path, AVFileTypeMPEG4);
    NSMutableDictionary *compression = [NSMutableDictionary dictionaryWithDictionary:@{
        AVVideoProfileLevelKey: (id)(main10 ? kVTProfileLevel_HEVC_Main10_AutoLevel : kVTProfileLevel_HEVC_Main_AutoLevel),
        AVVideoAllowFrameReorderingKey: @NO,
        AVVideoExpectedSourceFrameRateKey: @(fps),
    }];
    compression[main10 ? AVVideoQualityKey : AVVideoAverageBitRateKey] = main10 ? @1 : @1000000;
    if(main10)compression[(id)kVTCompressionPropertyKey_MasteringDisplayColorVolume]=[NSData dataWithBytes:hdrMastering length:sizeof(hdrMastering)];
    NSMutableDictionary *settings = [NSMutableDictionary dictionaryWithDictionary:@{
        AVVideoCodecKey: AVVideoCodecTypeHEVC,
        AVVideoWidthKey: @(width),
        AVVideoHeightKey: @(height),
        AVVideoCompressionPropertiesKey: compression,
    }];
    if (main10) settings[AVVideoColorPropertiesKey] = @{
        AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020,
        AVVideoTransferFunctionKey: AVVideoTransferFunction_SMPTE_ST_2084_PQ,
        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020,
    };
    CHECK([writer canApplyOutputSettings:settings forMediaType:AVMediaTypeVideo]);
    AVAssetWriterInput *input = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:settings];
    OSType pixelFormat = main10 ? kCVPixelFormatType_420YpCbCr10BiPlanarFullRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange;
    AVAssetWriterInputPixelBufferAdaptor *adaptor = [AVAssetWriterInputPixelBufferAdaptor
        assetWriterInputPixelBufferAdaptorWithAssetWriterInput:input sourcePixelBufferAttributes:pixelAttributes(pixelFormat)];
    startWriter(writer, input);
    for (unsigned index = 0; index < frames; index++) {
        CVPixelBufferRef image = makeFrame(adaptor.pixelBufferPool, index, main10);
        if(main10 && index==0)CVBufferSetAttachment(image,kCVImageBufferContentLightLevelInfoKey,
            (CFTypeRef)[NSData dataWithBytes:hdrLight length:sizeof(hdrLight)],kCVAttachmentMode_ShouldPropagate);
        checkWriter(input.readyForMoreMediaData && [adaptor appendPixelBuffer:image
            withPresentationTime:CMTimeMake(index, fps)], writer, "append raw image for HEVC");
        CVPixelBufferRelease(image);
    }
    finishWriter(writer, input);
}

static void remuxFullRangeHDR(const char *source, const char *destination) {
    NSURL *url = [NSURL fileURLWithPath:[NSString stringWithUTF8String:source]];
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:url options:nil];
    AVAssetTrack *track = [asset tracksWithMediaType:AVMediaTypeVideo].firstObject;
    CHECK(track);
    verifyPublicHDR((CMFormatDescriptionRef)track.formatDescriptions.firstObject, YES);
    AVSampleCursor *cursor = [track makeSampleCursorAtFirstSampleInDecodeOrder];
    AVSampleBufferGenerator *generator = [[AVSampleBufferGenerator alloc] initWithAsset:asset timebase:NULL];
    CHECK(cursor && generator);
    EncodeOutput output = {.count = frames, .main10 = YES};
    for (unsigned index = 0; index < frames; ++index) {
        AVSampleBufferRequest *request = [[AVSampleBufferRequest alloc] initWithStartCursor:cursor];
        NSError *error = nil;
        output.samples[index] = [generator createSampleBufferForRequest:request error:&error];
        [request release];
        CHECK(output.samples[index] && !error && CMSampleBufferGetDataBuffer(output.samples[index]));
        if (index + 1 < frames) CHECK([cursor stepInDecodeOrderByCount:1] == 1);
    }
    CHECK([cursor stepInDecodeOrderByCount:1] == 0);
    CMFormatDescriptionRef sourceFormat = CMSampleBufferGetFormatDescription(output.samples[0]);
    verifyPublicHDR(sourceFormat, YES);
    CMFormatDescriptionRef format = publicHDRFormat(sourceFormat);
    writePassthrough(destination, AVFileTypeMPEG4, &output, format);
    CFRelease(format);
    for (unsigned index = 0; index < frames; ++index) CFRelease(output.samples[index]);
    [generator release];
}

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc == 2 && !strcmp(argv[1], "disabled")) {
            VTCompressionSessionRef session = NULL;
            NSDictionary *specification = @{(id)kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder: @YES};
            OSStatus status = VTCompressionSessionCreate(NULL, width, height, kCMVideoCodecType_HEVC,
                (CFDictionaryRef)specification, (CFDictionaryRef)pixelAttributes(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange),
                NULL, compressed, NULL, &session);
            if ((status != kVTCouldNotFindVideoEncoderErr && status != kVTVideoEncoderNotAvailableNowErr) || session) {
                fprintf(stderr, "disabled HEVC backend returned status %d with session %p\n", (int)status, (void *)session);
                return 1;
            }
            return 0;
        }
        if (argc != 5 && argc != 7) return 2;
        BOOL main10 = !strcmp(argv[4], "main10");
        if (argc == 7 && !main10) return 2;
        if (main10) verifyTenBitLayout();
        encodePassthrough(argv[1], argc == 7 ? argv[5] : NULL, [NSString stringWithUTF8String:argv[3]], main10);
        encodeRaw(argv[2], main10);
        if (argc == 7) remuxFullRangeHDR(argv[2], argv[6]);
        printf("HEVC callbacks and writers completed %d frames each\n", frames);
    }
    return 0;
}
