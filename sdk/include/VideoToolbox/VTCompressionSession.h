/* SPDX-License-Identifier: MIT -- public LP64 VideoToolbox compression ABI. */
#pragma once
#include <CoreMedia/CoreMedia.h>
#include <CoreVideo/CoreVideo.h>
typedef struct OpaqueVTCompressionSession *VTCompressionSessionRef;
typedef CFTypeRef VTSessionRef;
typedef uint32_t VTEncodeInfoFlags;
typedef void (*VTCompressionOutputCallback)(void *,void *,OSStatus,VTEncodeInfoFlags,CMSampleBufferRef);
enum { kVTPropertyNotSupportedErr=-12900,kVTPropertyReadOnlyErr=-12901,
       kVTCouldNotFindVideoEncoderErr=-12908,kVTVideoEncoderMalfunctionErr=-12912,
       kVTVideoEncoderNotAvailableNowErr=-12915,
       kVTEncodeInfo_Asynchronous=1,kVTEncodeInfo_FrameDropped=2 };
#ifdef __cplusplus
extern "C" {
#endif
OSStatus VTCompressionSessionCreate(CFAllocatorRef,int32_t,int32_t,CMVideoCodecType,CFDictionaryRef,CFDictionaryRef,CFAllocatorRef,VTCompressionOutputCallback,void *,VTCompressionSessionRef *);
OSStatus VTCompressionSessionPrepareToEncodeFrames(VTCompressionSessionRef);
CVPixelBufferPoolRef VTCompressionSessionGetPixelBufferPool(VTCompressionSessionRef);
OSStatus VTCompressionSessionEncodeFrame(VTCompressionSessionRef,CVImageBufferRef,CMTime,CMTime,CFDictionaryRef,void *,VTEncodeInfoFlags *);
OSStatus VTCompressionSessionCompleteFrames(VTCompressionSessionRef,CMTime);
void VTCompressionSessionInvalidate(VTCompressionSessionRef);
OSStatus VTSessionSetProperty(VTSessionRef,CFStringRef,CFTypeRef);
OSStatus VTSessionSetProperties(VTSessionRef,CFDictionaryRef);
OSStatus VTSessionCopyProperty(VTSessionRef,CFStringRef,CFAllocatorRef,CFTypeRef *);
OSStatus VTSessionCopySupportedPropertyDictionary(VTSessionRef,CFDictionaryRef *);
OSStatus VTCopySupportedPropertyDictionaryForEncoder(int32_t width, int32_t height, CMVideoCodecType codec,
    CFDictionaryRef encoderSpecification, CFStringRef *encoderIDOut, CFDictionaryRef *supportedPropertiesOut);
extern CFStringRef const kVTPropertyTypeKey, kVTPropertyReadWriteStatusKey;
extern CFStringRef const kVTPropertyShouldBeSerializedKey, kVTPropertySupportedValueListKey;
extern CFStringRef const kVTPropertySupportedValueMinimumKey, kVTPropertySupportedValueMaximumKey;
extern CFStringRef const kVTPropertyDocumentationKey;
extern CFStringRef const kVTPropertyType_Boolean, kVTPropertyType_Number, kVTPropertyType_Enumeration;
extern CFStringRef const kVTPropertyReadWriteStatus_ReadOnly, kVTPropertyReadWriteStatus_ReadWrite;
void VTRegisterProfessionalVideoWorkflowVideoEncoders(void);
#ifdef __cplusplus
}
#endif
