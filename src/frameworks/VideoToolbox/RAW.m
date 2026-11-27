/* SPDX-License-Identifier: MIT -- RAW processor / extra VT ABI. */
#include <VideoToolbox/VideoToolbox.h>
#include <VideoToolbox/VTCodecRegistry.h>
#include <stdlib.h>

OSStatus VTCopyRAWProcessorExtensionProperties(CMVideoCodecType type, CFArrayRef *out) {
    (void)type;
    if (!out) return -50;
    *out = CFArrayCreate(NULL, NULL, 0, &kCFTypeArrayCallBacks);
    return 0;
}
OSStatus VTCopyVideoDecoderExtensionProperties(CMVideoCodecType type, CFArrayRef *out) {
    (void)type;
    if (!out) return -50;
    *out = CFArrayCreate(NULL, NULL, 0, &kCFTypeArrayCallBacks);
    return 0;
}
OSStatus VTCreateCGImageFromCVPixelBuffer(CVPixelBufferRef buffer, CFDictionaryRef options, CGImageRef *out) {
    (void)buffer;(void)options;
    if (!out) return -50;
    *out = NULL;
    return -1;
}
OSStatus VTDecompressionSessionCopyBlackPixelBuffer(VTDecompressionSessionRef session, CVPixelBufferRef *out) {
    (void)session;
    if (!out) return -50;
    *out = NULL;
    return -1;
}
OSStatus VTDecompressionSessionSetMultiImageCallback(VTDecompressionSessionRef session, void *callback, void *refcon) {
    (void)session;(void)callback;(void)refcon;
    return 0;
}
Boolean VTIsStereoMVHEVCDecodeSupported(void) { return 0; }
Boolean VTIsStereoMVHEVCEncodeSupported(void) { return 0; }

struct MineVTRAWSession { int dummy; };
OSStatus VTRAWProcessingSessionCreate(CFAllocatorRef alloc, CMVideoFormatDescriptionRef format,
                                      CFDictionaryRef sessionOptions, CFDictionaryRef pixelBufferAttributes,
                                      VTRAWProcessingSessionRef *out) {
    (void)alloc;(void)format;(void)sessionOptions;(void)pixelBufferAttributes;
    if (!out) return -50;
    *out = calloc(1, sizeof(struct MineVTRAWSession));
    return *out ? 0 : -108;
}
void VTRAWProcessingSessionInvalidate(VTRAWProcessingSessionRef s) { free(s); }
OSStatus VTRAWProcessingSessionCompleteFrames(VTRAWProcessingSessionRef s) { return s ? 0 : -50; }
OSStatus VTRAWProcessingSessionCopyProcessingParameters(VTRAWProcessingSessionRef s, CFDictionaryRef *out) {
    if (!s || !out) return -50;
    *out = CFDictionaryCreate(NULL, NULL, NULL, 0, NULL, NULL);
    return 0;
}
OSStatus VTRAWProcessingSessionSetProcessingParameters(VTRAWProcessingSessionRef s, CFDictionaryRef p) {
    (void)p;
    return s ? 0 : -50;
}
OSStatus VTRAWProcessingSessionProcessFrame(VTRAWProcessingSessionRef s, CVPixelBufferRef frame, CMTime pts,
                                            CFDictionaryRef attachments, void *refcon) {
    (void)frame;(void)pts;(void)attachments;(void)refcon;
    return s ? -1 : -50;
}
void *VTRAWProcessorCache(void) { return NULL; }
