/* SPDX-License-Identifier: MIT -- independently declared public LP64 ABI. */
#pragma once
#include <CoreMedia/CoreMedia.h>
#include <CoreMedia/CMBaseObject.h>
#include <CoreAudio/CoreAudioTypes.h>
typedef struct OpaqueMTPluginByteSource *MTPluginByteSourceRef;
typedef struct OpaqueMTPluginFormatReader *MTPluginFormatReaderRef;
typedef struct OpaqueMTPluginTrackReader *MTPluginTrackReaderRef;
typedef struct OpaqueMTPluginSampleCursor *MTPluginSampleCursorRef;
typedef struct OpaqueMTPluginMetadataItem *MTPluginMetadataItemRef;
typedef OSStatus (*MTPluginFormatReaderFactory)(MTPluginByteSourceRef,CFAllocatorRef,CFDictionaryRef,MTPluginFormatReaderRef *);
typedef struct MTPluginFormatReaderClass {
    unsigned long version;
    OSStatus (*copyTrackArray)(MTPluginFormatReaderRef,CFArrayRef *);
    OSStatus (*parseAdditionalFragments)(MTPluginFormatReaderRef,uint32_t,uint32_t *);
} MTPluginFormatReaderClass;
typedef struct MTPluginTrackReaderClass {
    unsigned long version;
    OSStatus (*getTrackInfo)(MTPluginTrackReaderRef,CMPersistentTrackID *,uint32_t *);
    CMItemCount (*getTrackEditCount)(MTPluginTrackReaderRef);
    OSStatus (*getTrackEditWithIndex)(MTPluginTrackReaderRef,CMItemCount,CMTimeMapping *);
    OSStatus (*createCursorAtPresentationTimeStamp)(MTPluginTrackReaderRef,CMTime,MTPluginSampleCursorRef *);
    OSStatus (*createCursorAtFirstSampleInDecodeOrder)(MTPluginTrackReaderRef,MTPluginSampleCursorRef *);
    OSStatus (*createCursorAtLastSampleInDecodeOrder)(MTPluginTrackReaderRef,MTPluginSampleCursorRef *);
} MTPluginTrackReaderClass;
enum { kMTPluginFormatReaderError_AllocationFailure=-16501, kMTPluginFormatReaderError_ParsingFailure=-16503,
       kMTPluginByteSourceError_EndOfStream=-16511 };
typedef struct opaqueMTAudioProcessingTap *MTAudioProcessingTapRef;
typedef uint32_t MTAudioProcessingTapFlags,MTAudioProcessingTapCreationFlags;
typedef void (*MTAudioProcessingTapInitCallback)(MTAudioProcessingTapRef,void *,void **);
typedef void (*MTAudioProcessingTapFinalizeCallback)(MTAudioProcessingTapRef);
typedef void (*MTAudioProcessingTapPrepareCallback)(MTAudioProcessingTapRef,CMItemCount,const AudioStreamBasicDescription *);
typedef void (*MTAudioProcessingTapUnprepareCallback)(MTAudioProcessingTapRef);
typedef void (*MTAudioProcessingTapProcessCallback)(MTAudioProcessingTapRef,CMItemCount,MTAudioProcessingTapFlags,AudioBufferList *,CMItemCount *,MTAudioProcessingTapFlags *);
/* Public ABI is 4-byte packed, including its 64-bit pointers. The original
 * caller independently confirms offsets 0/4/12/20/28/36/44 (52 bytes). */
#pragma pack(push,4)
typedef struct MTAudioProcessingTapCallbacks {
 int32_t version;void *clientInfo;
 MTAudioProcessingTapInitCallback init;
 MTAudioProcessingTapFinalizeCallback finalize;
 MTAudioProcessingTapPrepareCallback prepare;
 MTAudioProcessingTapUnprepareCallback unprepare;
 MTAudioProcessingTapProcessCallback process;
} MTAudioProcessingTapCallbacks;
#pragma pack(pop)
enum { kMTAudioProcessingTapCallbacksVersion_0=0,
 kMTAudioProcessingTapCreationFlag_PreEffects=1,
 kMTAudioProcessingTapCreationFlag_PostEffects=2,
 kMTAudioProcessingTapFlag_StartOfStream=256,
 kMTAudioProcessingTapFlag_EndOfStream=512 };
#ifdef __cplusplus
extern "C" {
#endif
OSStatus MTAudioProcessingTapCreate(CFAllocatorRef,const MTAudioProcessingTapCallbacks *,MTAudioProcessingTapCreationFlags,MTAudioProcessingTapRef *);
CMBaseClassID MTPluginFormatReaderGetClassID(void);
CMBaseClassID MTPluginTrackReaderGetClassID(void);
CMBaseClassID MTPluginSampleCursorGetClassID(void);
CMBaseObjectRef MTPluginFormatReaderGetCMBaseObject(MTPluginFormatReaderRef);
CMBaseObjectRef MTPluginTrackReaderGetCMBaseObject(MTPluginTrackReaderRef);
CMBaseObjectRef MTPluginSampleCursorGetCMBaseObject(MTPluginSampleCursorRef);
OSStatus MTPluginMetadataItemCreate(CFAllocatorRef,MTPluginMetadataItemRef *);
void MTPluginMetadataItemSetKey(MTPluginMetadataItemRef,CFTypeRef);
void MTPluginMetadataItemSetValue(MTPluginMetadataItemRef,CFTypeRef);
void MTPluginMetadataItemSetDataType(MTPluginMetadataItemRef,CFStringRef);
extern CFStringRef const kMTPluginFormatReaderProperty_Duration;
extern CFStringRef const kMTPluginFormatReaderProperty_Metadata;
extern CFStringRef const kMTPluginFormatReaderProperty_MetadataFormat;
extern CFStringRef const kMTPluginFormatReaderProperty_MetadataKeySpace;
extern CFStringRef const kMTPluginTrackReaderProperty_FrameReorderingRequired;
extern CFStringRef const kMTPluginTrackReaderProperty_Metadata;
extern CFStringRef const kMTPluginTrackReaderProperty_Dimensions;
extern CFStringRef const kMTPluginTrackReaderProperty_Enabled;
extern CFStringRef const kMTPluginTrackReaderProperty_EstimatedDataRate;
extern CFStringRef const kMTPluginTrackReaderProperty_FormatDescriptionArray;
extern CFStringRef const kMTPluginTrackReaderProperty_NaturalTimescale;
extern CFStringRef const kMTPluginTrackReaderProperty_NominalFrameRate;
extern CFStringRef const kMTPluginTrackReaderProperty_PreferredTransform;
extern CFStringRef const kMTPluginTrackReaderProperty_TotalSampleDataLength;
extern CFStringRef const kMTPluginTrackReaderProperty_UneditedDuration;
CFTypeID MTPluginByteSourceGetTypeID(void);
int64_t MTPluginByteSourceGetLength(MTPluginByteSourceRef);
OSStatus MTPluginByteSourceRead(MTPluginByteSourceRef,size_t,int64_t,void *,size_t *);
CFStringRef MTPluginByteSourceCopyFileName(MTPluginByteSourceRef);
OSStatus MTPluginByteSourceCopyFileNamesInRelativeDirectory(MTPluginByteSourceRef,CFStringRef,CFIndex *,
    const void *,const void *,const void *,CFArrayRef *);
OSStatus MTPluginByteSourceCreateAuxiliaryByteSource(MTPluginByteSourceRef,CFStringRef,CFDictionaryRef,MTPluginByteSourceRef *);
CFStringRef MTCopyLocalizedNameForMediaType(uint32_t);
CFStringRef MTCopyLocalizedNameForMediaSubType(uint32_t, uint32_t);
void MTRegisterPluginFormatReaderBundleDirectory(CFURLRef directory);
void MTRegisterProfessionalVideoWorkflowFormatReaders(void);
void *MTAudioProcessingTapGetStorage(MTAudioProcessingTapRef);
OSStatus MTAudioProcessingTapGetSourceAudio(MTAudioProcessingTapRef,CMItemCount,AudioBufferList *,MTAudioProcessingTapFlags *,CMTimeRange *,CMItemCount *);
#ifdef __cplusplus
}
#endif
