/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreGraphics/CGImage.h>
#include <CoreMedia/CoreMedia.h>
#include <CoreMedia/CMBaseObject.h>
#include <VideoToolbox/VideoToolbox.h>
typedef OSStatus (*VTVideoCodecFactory)(CMVideoCodecType, CFAllocatorRef, CMBaseObjectRef *);
#ifdef __cplusplus
extern "C" {
#endif
void VTRegisterVideoDecoderBundleDirectory(CFURLRef directory);
void VTRegisterVideoEncoderBundleDirectory(CFURLRef directory);
OSStatus VTRegisterVideoDecoderWithInfo(CMVideoCodecType, CFDictionaryRef, VTVideoCodecFactory);
OSStatus VTRegisterVideoEncoderWithInfo(CMVideoCodecType, CFDictionaryRef, VTVideoCodecFactory);
void VTRegisterProfessionalVideoWorkflowVideoDecoders(void);
void VTRegisterProfessionalVideoWorkflowVideoEncoders(void);
OSStatus VTCopyVideoEncoderList(CFDictionaryRef options, CFArrayRef *out);
OSStatus VTCopyRAWProcessorExtensionProperties(CMVideoCodecType, CFArrayRef *);
OSStatus VTCopyVideoDecoderExtensionProperties(CMVideoCodecType, CFArrayRef *);
OSStatus VTCreateCGImageFromCVPixelBuffer(CVPixelBufferRef, CFDictionaryRef, CGImageRef *);
OSStatus VTDecompressionSessionCopyBlackPixelBuffer(VTDecompressionSessionRef, CVPixelBufferRef *);
OSStatus VTDecompressionSessionSetMultiImageCallback(VTDecompressionSessionRef, void *, void *);
Boolean VTIsStereoMVHEVCDecodeSupported(void);
Boolean VTIsStereoMVHEVCEncodeSupported(void);
typedef struct MineVTRAWSession *VTRAWProcessingSessionRef;
OSStatus VTRAWProcessingSessionCreate(CFAllocatorRef, CMVideoFormatDescriptionRef, CFDictionaryRef, CFDictionaryRef,
                                      VTRAWProcessingSessionRef *);
void VTRAWProcessingSessionInvalidate(VTRAWProcessingSessionRef);
OSStatus VTRAWProcessingSessionCompleteFrames(VTRAWProcessingSessionRef);
OSStatus VTRAWProcessingSessionCopyProcessingParameters(VTRAWProcessingSessionRef, CFDictionaryRef *);
OSStatus VTRAWProcessingSessionSetProcessingParameters(VTRAWProcessingSessionRef, CFDictionaryRef);
OSStatus VTRAWProcessingSessionProcessFrame(VTRAWProcessingSessionRef, CVPixelBufferRef, CMTime, CFDictionaryRef, void *);
void *VTRAWProcessorCache(void);
extern CFStringRef const kVTVideoEncoderList_CodecType, kVTVideoEncoderList_CodecName,
    kVTVideoEncoderList_EncoderID, kVTVideoEncoderList_EncoderName, kVTVideoEncoderList_DisplayName,
    kVTVideoEncoderList_IsHardwareAccelerated;
extern CFStringRef const kVTVideoEncoderSpecification_EncoderID;
CMBaseClassID VTVideoDecoderGetClassID(void);
CMBaseClassID VTVideoEncoderGetClassID(void);
CMBaseObjectRef VTVideoDecoderGetCMBaseObject(CMBaseObjectRef);
CMBaseObjectRef VTVideoEncoderGetCMBaseObject(CMBaseObjectRef);
CFDictionaryRef VTDecoderSessionGetDestinationPixelBufferAttributes(void *);
CVPixelBufferPoolRef VTDecoderSessionGetPixelBufferPool(void *);
OSStatus VTDecoderSessionSetPixelBufferAttributes(void *, CFDictionaryRef);
OSStatus VTDecoderSessionEmitDecodedFrame(void *, void *frame, OSStatus, uint32_t flags, CVImageBufferRef);
OSStatus VTEncoderSessionSetPixelBufferAttributes(void *, CFDictionaryRef);
OSStatus VTEncoderSessionCreateVideoFormatDescription(void *, CMVideoCodecType, int32_t, int32_t,
                                                       CFDictionaryRef, CMVideoFormatDescriptionRef *);
OSStatus VTEncoderSessionCreateCMBlockBuffer(void *, size_t, CMBlockBufferRef *);
OSStatus VTEncoderSessionEmitEncodedFrame(void *, void *frame, OSStatus, VTEncodeInfoFlags,
                                          CMSampleBufferRef);
OSStatus VTEncoderSessionEnqueuePresentationTimeStamp(void *, CMTime);
OSStatus VTEncoderSessionDequeueDecodeTimeStamp(void *, CMTime *);
#ifdef __cplusplus
}
#endif
