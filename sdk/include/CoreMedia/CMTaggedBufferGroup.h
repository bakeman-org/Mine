/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreMedia/CoreMedia.h>
#include <CoreMedia/CMTag.h>

typedef struct CMTag CMTag;
typedef const struct OpaqueCMTagCollection *CMTagCollectionRef;

enum {
    kCMTaggedBufferGroupError_ParamErr=-15780,
    kCMTaggedBufferGroupError_AllocationFailed=-15781
};
#ifdef __cplusplus
extern "C" {
#endif
CFTypeID CMTaggedBufferGroupGetTypeID(void);
OSStatus CMTaggedBufferGroupCreate(CFAllocatorRef,CFArrayRef,CFArrayRef,CMTaggedBufferGroupRef *);
CMItemCount CMTaggedBufferGroupGetCount(CMTaggedBufferGroupRef);
CMTagCollectionRef CMTaggedBufferGroupGetTagCollectionAtIndex(CMTaggedBufferGroupRef,CFIndex);
CVPixelBufferRef CMTaggedBufferGroupGetCVPixelBufferAtIndex(CMTaggedBufferGroupRef,CFIndex);
CMSampleBufferRef CMTaggedBufferGroupGetCMSampleBufferAtIndex(CMTaggedBufferGroupRef,CFIndex);
CVPixelBufferRef CMTaggedBufferGroupGetCVPixelBufferForTag(CMTaggedBufferGroupRef,CMTag,CFIndex *);
OSStatus CMTaggedBufferGroupFormatDescriptionCreateForTaggedBufferGroup(CFAllocatorRef,CMTaggedBufferGroupRef,CMTaggedBufferGroupFormatDescriptionRef *);
OSStatus CMTaggedBufferGroupFormatDescriptionCreateForTaggedBufferGroupWithExtensions(CFAllocatorRef,CMTaggedBufferGroupRef,CFDictionaryRef,CMTaggedBufferGroupFormatDescriptionRef *);
Boolean CMTaggedBufferGroupFormatDescriptionMatchesTaggedBufferGroup(CMTaggedBufferGroupFormatDescriptionRef,CMTaggedBufferGroupRef);
#ifdef __cplusplus
}
#endif
