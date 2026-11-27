/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreMedia/CoreMedia.h>
typedef uint32_t CMTimeCodeFormatType;
typedef CMFormatDescriptionRef CMTimeCodeFormatDescriptionRef;
typedef CFStringRef CMSoundDescriptionFlavor, CMTimeCodeDescriptionFlavor, CMMetadataDescriptionFlavor;
enum {
    kCMFormatDescriptionBridgeError_InvalidParameter = -12712,
    kCMFormatDescriptionBridgeError_AllocationFailed = -12713,
    kCMFormatDescriptionBridgeError_InvalidSerializedSampleDescription = -12714,
    kCMFormatDescriptionBridgeError_InvalidFormatDescription = -12715,
    kCMFormatDescriptionBridgeError_IncompatibleFormatDescription = -12716,
    kCMFormatDescriptionBridgeError_UnsupportedSampleDescriptionFlavor = -12717
};
enum {
    kCMTimeCodeFormatType_TimeCode32 = 'tmcd', kCMTimeCodeFormatType_TimeCode64 = 'tc64',
    kCMTimeCodeFormatType_Counter32 = 'cn32', kCMTimeCodeFormatType_Counter64 = 'cn64',
    kCMTimeCodeFlag_DropFrame = 1, kCMTimeCodeFlag_24HourMax = 2, kCMTimeCodeFlag_NegTimesOK = 4,
    kCMMetadataFormatType_ICY = 'icy ', kCMMetadataFormatType_ID3 = 'id3 ',
    kCMMetadataFormatType_Boxed = 'mebx', kCMMetadataFormatType_EMSG = 'emsg'
};
#ifdef __cplusplus
extern "C" {
#endif
extern const CMSoundDescriptionFlavor kCMSoundDescriptionFlavor_QuickTimeMovie,
    kCMSoundDescriptionFlavor_QuickTimeMovieV2, kCMSoundDescriptionFlavor_ISOFamily, kCMSoundDescriptionFlavor_3GPFamily;
extern CFStringRef const kCMTimeCodeFormatDescriptionExtension_SourceReferenceName,
    kCMTimeCodeFormatDescriptionKey_Value, kCMTimeCodeFormatDescriptionKey_LangCode;
extern CFStringRef const kCMFormatDescriptionExtensionKey_MetadataKeyTable, kCMMetadataFormatDescriptionKey_Namespace,
    kCMMetadataFormatDescriptionKey_Value, kCMMetadataFormatDescriptionKey_LocalID, kCMMetadataFormatDescriptionKey_DataType,
    kCMMetadataFormatDescriptionKey_DataTypeNamespace, kCMMetadataFormatDescriptionKey_LanguageTag;
extern CFStringRef const kCMTextFormatDescriptionColor_Alpha,kCMTextFormatDescriptionColor_Blue,
    kCMTextFormatDescriptionColor_Green,kCMTextFormatDescriptionColor_Red,
    kCMTextFormatDescriptionExtension_BackgroundColor,kCMTextFormatDescriptionExtension_DefaultStyle,
    kCMTextFormatDescriptionExtension_DefaultTextBox,kCMTextFormatDescriptionExtension_DisplayFlags,
    kCMTextFormatDescriptionExtension_FontTable,kCMTextFormatDescriptionExtension_HorizontalJustification,
    kCMTextFormatDescriptionExtension_TextJustification,kCMTextFormatDescriptionExtension_VerticalJustification,
    kCMTextFormatDescriptionRect_Bottom,kCMTextFormatDescriptionRect_Left,kCMTextFormatDescriptionRect_Right,
    kCMTextFormatDescriptionRect_Top,kCMTextFormatDescriptionStyle_Ascent,kCMTextFormatDescriptionStyle_EndChar,
    kCMTextFormatDescriptionStyle_Font,kCMTextFormatDescriptionStyle_FontFace,kCMTextFormatDescriptionStyle_FontSize,
    kCMTextFormatDescriptionStyle_ForegroundColor,kCMTextFormatDescriptionStyle_Height,kCMTextFormatDescriptionStyle_StartChar;
OSStatus CMFormatDescriptionCreate(CFAllocatorRef, uint32_t mediaType, uint32_t mediaSubType, CFDictionaryRef, CMFormatDescriptionRef *);
OSStatus CMTimeCodeFormatDescriptionCreate(CFAllocatorRef, CMTimeCodeFormatType, CMTime duration, uint32_t quanta,
                                          uint32_t flags, CFDictionaryRef, CMTimeCodeFormatDescriptionRef *);
CMTime CMTimeCodeFormatDescriptionGetFrameDuration(CMTimeCodeFormatDescriptionRef);
uint32_t CMTimeCodeFormatDescriptionGetFrameQuanta(CMTimeCodeFormatDescriptionRef);
uint32_t CMTimeCodeFormatDescriptionGetTimeCodeFlags(CMTimeCodeFormatDescriptionRef);
OSStatus CMAudioFormatDescriptionCreateFromBigEndianSoundDescriptionData(CFAllocatorRef, const uint8_t *, size_t,
                                                    CMSoundDescriptionFlavor, CMAudioFormatDescriptionRef *);
OSStatus CMTimeCodeFormatDescriptionCreateFromBigEndianTimeCodeDescriptionData(CFAllocatorRef, const uint8_t *, size_t,
                                                    CMTimeCodeDescriptionFlavor, CMTimeCodeFormatDescriptionRef *);
OSStatus CMMetadataFormatDescriptionCreateFromBigEndianMetadataDescriptionData(CFAllocatorRef, const uint8_t *, size_t,
                                                    CMMetadataDescriptionFlavor, CMMetadataFormatDescriptionRef *);
CFDictionaryRef CMMetadataFormatDescriptionGetKeyWithLocalID(CMMetadataFormatDescriptionRef, uint32_t);
#ifdef __cplusplus
}
#endif
