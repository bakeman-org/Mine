/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreMedia/CoreMedia.h>
#include <CoreFoundation/CFArray.h>
#include <CoreFoundation/CFString.h>

typedef uint32_t CMTagCategory, CMTagDataType;
typedef uint64_t CMTagValue, CMStereoViewComponents;
typedef struct CMTag { CMTagCategory category; CMTagDataType dataType; CMTagValue value; } CMTag;
typedef const struct OpaqueCMTagCollection *CMTagCollectionRef;
typedef struct OpaqueCMTagCollection *CMMutableTagCollectionRef;
enum {
    kCMTagCategory_Undefined=0, kCMTagCategory_MediaType='mdia', kCMTagCategory_MediaSubType='msub',
    kCMTagCategory_TrackID='trak', kCMTagCategory_ChannelID='vchn', kCMTagCategory_VideoLayerID='vlay',
    kCMTagCategory_PixelFormat='pixf', kCMTagCategory_PackingType='pack', kCMTagCategory_ProjectionType='proj',
    kCMTagCategory_StereoView='eyes', kCMTagCategory_StereoViewInterpretation='eyip'
};
enum { kCMTagDataType_Invalid=0, kCMTagDataType_SInt64=2, kCMTagDataType_Float64=3, kCMTagDataType_OSType=5, kCMTagDataType_Flags=7 };
enum { kCMStereoView_None=0, kCMStereoView_LeftEye=1, kCMStereoView_RightEye=2 };
enum {
    kCMTagCollectionError_ParamErr=-15740, kCMTagCollectionError_AllocationFailed=-15741,
    kCMTagCollectionError_InternalError=-15742, kCMTagCollectionError_InvalidTag=-15743,
    kCMTagCollectionError_TagNotFound=-15746, kCMTagCollectionError_ExhaustedBufferSize=-15748
};
#ifdef __cplusplus
extern "C" {
#endif
extern const CMTag kCMTagInvalid, kCMTagStereoLeftEye, kCMTagStereoRightEye, kCMTagStereoLeftAndRightEye, kCMTagStereoNone;
extern const CMTag kCMTagMediaTypeVideo, kCMTagMediaTypeAudio, kCMTagMediaTypeMetadata, kCMTagMediaSubTypeMebx;
CMTag CMTagMakeWithSInt64Value(CMTagCategory, int64_t);
CMTag CMTagMakeWithFloat64Value(CMTagCategory, double);
CMTag CMTagMakeWithOSTypeValue(CMTagCategory, uint32_t);
CMTag CMTagMakeWithFlagsValue(CMTagCategory, uint64_t);
int64_t CMTagGetSInt64Value(CMTag);
double CMTagGetFloat64Value(CMTag);
uint32_t CMTagGetOSTypeValue(CMTag);
uint64_t CMTagGetFlagsValue(CMTag);
Boolean CMTagHasSInt64Value(CMTag);
Boolean CMTagHasFloat64Value(CMTag);
Boolean CMTagHasOSTypeValue(CMTag);
Boolean CMTagHasFlagsValue(CMTag);
Boolean CMTagEqualToTag(CMTag, CMTag);
CFComparisonResult CMTagCompare(CMTag, CMTag);
CFHashCode CMTagHash(CMTag);
static inline CMTagCategory CMTagGetCategory(CMTag tag) { return tag.category; }
static inline CMTagDataType CMTagGetDataType(CMTag tag) { return tag.dataType; }
static inline CMTagValue CMTagGetValue(CMTag tag) { return tag.value; }
static inline Boolean CMTagHasCategory(CMTag tag, CMTagCategory category) { return tag.category == category; }
static inline Boolean CMTagIsValid(CMTag tag) { return tag.dataType != kCMTagDataType_Invalid; }
CFTypeID CMTagCollectionGetTypeID(void);
OSStatus CMTagCollectionCreate(CFAllocatorRef, const CMTag *, CMItemCount, CMTagCollectionRef *);
OSStatus CMTagCollectionCreateMutable(CFAllocatorRef, CFIndex capacity, CMMutableTagCollectionRef *);
OSStatus CMTagCollectionCreateCopy(CFAllocatorRef, CMTagCollectionRef, CMTagCollectionRef *);
OSStatus CMTagCollectionCreateMutableCopy(CFAllocatorRef, CMTagCollectionRef, CMMutableTagCollectionRef *);
CMItemCount CMTagCollectionGetCount(CMTagCollectionRef);
CMItemCount CMTagCollectionGetCountOfCategory(CMTagCollectionRef, CMTagCategory);
Boolean CMTagCollectionContainsTag(CMTagCollectionRef, CMTag);
Boolean CMTagCollectionContainsCategory(CMTagCollectionRef, CMTagCategory);
Boolean CMTagCollectionContainsSpecifiedTags(CMTagCollectionRef, const CMTag *, CMItemCount);
Boolean CMTagCollectionContainsTagsOfCollection(CMTagCollectionRef, CMTagCollectionRef);
OSStatus CMTagCollectionGetTags(CMTagCollectionRef, CMTag *, CMItemCount, CMItemCount *);
OSStatus CMTagCollectionGetTagsWithCategory(CMTagCollectionRef, CMTagCategory, CMTag *, CMItemCount, CMItemCount *);
OSStatus CMTagCollectionAddTag(CMMutableTagCollectionRef, CMTag);
OSStatus CMTagCollectionRemoveTag(CMMutableTagCollectionRef, CMTag);
OSStatus CMTagCollectionRemoveAllTags(CMMutableTagCollectionRef);
OSStatus CMTagCollectionRemoveAllTagsOfCategory(CMMutableTagCollectionRef, CMTagCategory);
OSStatus CMVideoFormatDescriptionCopyTagCollectionArray(CMVideoFormatDescriptionRef, CFArrayRef *);
#ifdef __cplusplus
}
#endif
