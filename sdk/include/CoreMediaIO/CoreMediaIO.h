/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreFoundation/CFBase.h>
#include <CoreAudio/CoreAudioTypes.h>
#include <CoreMedia/CMSimpleQueue.h>
#include <CoreServices/Components.h>
typedef UInt32 CMIOObjectID, CMIODeviceID, CMIOStreamID, CMIOClassID;
typedef UInt32 CMIOObjectPropertySelector, CMIOObjectPropertyScope, CMIOObjectPropertyElement;
typedef struct CMIOObjectPropertyAddress {
    CMIOObjectPropertySelector mSelector;
    CMIOObjectPropertyScope mScope;
    CMIOObjectPropertyElement mElement;
} CMIOObjectPropertyAddress;
typedef OSStatus (*CMIOObjectPropertyListenerProc)(CMIOObjectID, UInt32,
    const CMIOObjectPropertyAddress *, void *);
typedef void (*CMIODeviceStreamQueueAlteredProc)(CMIOStreamID, void *, void *);

typedef struct OpaqueCMIOGraph *CMIOGraphRef;
typedef UInt32 CMIOGraphNode;
typedef struct CMIOGraphConnection {
    CMIOGraphNode sourceNode;
    UInt32 sourceOutput;
    CMIOGraphNode destinationNode;
    UInt32 destinationInput;
    UInt32 flags;
} CMIOGraphConnection;
typedef void (*CMIOGraphPropertyListenerProc)(void *, CMIOGraphRef, CMIOGraphNode,
    UInt32, UInt32, UInt32, UInt32);

enum {
    kCMIOObjectUnknown = 0, kCMIOObjectSystemObject = 1,
    kCMIOSystemObjectClassID = 'asys', kCMIODeviceClassID = 'adev', kCMIOStreamClassID = 'astr',
    kCMIOObjectPropertyScopeGlobal = 'glob', kCMIOObjectPropertyElementMain = 0,
    kCMIOObjectPropertyElementMaster = kCMIOObjectPropertyElementMain,
    kCMIODevicePropertyScopeInput = 'inpt', kCMIODevicePropertyScopeOutput = 'outp',
    kCMIOObjectPropertyClass = 'clas', kCMIOObjectPropertyOwner = 'stdv',
    kCMIOObjectPropertyName = 'lnam', kCMIOObjectPropertyOwnedObjects = 'ownd',
    kCMIOHardwarePropertyDevices = 'dev#',
    kCMIOHardwarePropertyDefaultInputDevice = 'dIn ',
    kCMIOHardwarePropertyDefaultOutputDevice = 'dOut',
    kCMIODevicePropertyDeviceUID = 'uid ', kCMIODevicePropertyDeviceIsAlive = 'livn',
    kCMIODevicePropertyDeviceIsRunning = 'goin', kCMIODevicePropertyStreams = 'stm#',
    kCMIOStreamPropertyDirection = 'sdir', kCMIOStreamPropertyFormatDescription = 'pft ',
    kCMIOStreamPropertyFrameRate = 'nfrt',
    kCMIOHardwareNoError = 0, kCMIOHardwareUnknownPropertyError = 'who?',
    kCMIOHardwareBadPropertySizeError = '!siz', kCMIOHardwareIllegalOperationError = 'nope',
    kCMIOHardwareBadObjectError = '!obj', kCMIOHardwareBadDeviceError = '!dev',
    kCMIOHardwareBadStreamError = '!str', kCMIOHardwareUnsupportedOperationError = 'unop'
};

#ifdef __cplusplus
extern "C" {
#endif
Boolean CMIOObjectHasProperty(CMIOObjectID, const CMIOObjectPropertyAddress *);
OSStatus CMIOObjectIsPropertySettable(CMIOObjectID, const CMIOObjectPropertyAddress *, Boolean *);
OSStatus CMIOObjectGetPropertyDataSize(CMIOObjectID, const CMIOObjectPropertyAddress *, UInt32,
    const void *, UInt32 *);
OSStatus CMIOObjectGetPropertyData(CMIOObjectID, const CMIOObjectPropertyAddress *, UInt32,
    const void *, UInt32, UInt32 *, void *);
OSStatus CMIOObjectSetPropertyData(CMIOObjectID, const CMIOObjectPropertyAddress *, UInt32,
    const void *, UInt32, const void *);
OSStatus CMIOObjectAddPropertyListener(CMIOObjectID, const CMIOObjectPropertyAddress *,
    CMIOObjectPropertyListenerProc, void *);
OSStatus CMIOObjectRemovePropertyListener(CMIOObjectID, const CMIOObjectPropertyAddress *,
    CMIOObjectPropertyListenerProc, void *);
OSStatus CMIODeviceStartStream(CMIODeviceID, CMIOStreamID);
OSStatus CMIODeviceStopStream(CMIODeviceID, CMIOStreamID);
OSStatus CMIOStreamCopyBufferQueue(CMIOStreamID, CMIODeviceStreamQueueAlteredProc, void *, CMSimpleQueueRef *);
OSStatus CMIOStreamDeckPlay(CMIOStreamID);
OSStatus CMIOStreamDeckStop(CMIOStreamID);
OSStatus CMIOStreamDeckJog(CMIOStreamID, SInt32);
OSStatus CMIOStreamDeckCueTo(CMIOStreamID, double, Boolean);

OSStatus CMIOGraphCreate(CFAllocatorRef, CMIOGraphRef *);
void CMIOGraphRelease(CMIOGraphRef);
OSStatus CMIOGraphCreateNode(CMIOGraphRef, UInt32 designation, UInt32 index, ComponentInstance,
    const ComponentDescription *, CFDictionaryRef, CMIOGraphNode *);
OSStatus CMIOGraphGetNodeByFunctionalDesignationAndIndex(CMIOGraphRef, UInt32, UInt32, CMIOGraphNode *);
OSStatus CMIOGraphGetNodeInfo(CMIOGraphRef, CMIOGraphNode, UInt32 *, UInt32 *,
    ComponentDescription *, ComponentInstance *, void **);
OSStatus CMIOGraphCountNodeConnections(CMIOGraphRef, CMIOGraphNode, UInt32 *);
OSStatus CMIOGraphGetNodeConnections(CMIOGraphRef, CMIOGraphNode, UInt32, CMIOGraphConnection *, UInt32 *);
OSStatus CMIOGraphConnectNodeInput(CMIOGraphRef, CMIOGraphNode, UInt32, CMIOGraphNode, UInt32);
OSStatus CMIOGraphGetProperty(CMIOGraphRef, CMIOGraphNode, UInt32, UInt32, UInt32, UInt32, void *, UInt32, UInt32 *);
OSStatus CMIOGraphSetProperty(CMIOGraphRef, CMIOGraphNode, UInt32, UInt32, UInt32, UInt32, const void *, UInt32);
OSStatus CMIOGraphAddPropertyListener(CMIOGraphRef, CMIOGraphNode, UInt32, UInt32, UInt32, UInt32,
    CMIOGraphPropertyListenerProc, void *);
OSStatus CMIOGraphRemovePropertyListener(CMIOGraphRef, CMIOGraphNode, UInt32, UInt32, UInt32, UInt32,
    CMIOGraphPropertyListenerProc, void *);
OSStatus CMIOGraphInitialize(CMIOGraphRef);
OSStatus CMIOGraphUninitialize(CMIOGraphRef);
OSStatus CMIOGraphStart(CMIOGraphRef);
OSStatus CMIOGraphStop(CMIOGraphRef);
OSStatus CMIOGraphPause(CMIOGraphRef);
OSStatus CMIOGraphResume(CMIOGraphRef);

extern const CFStringRef kCMIOSampleBufferAttachmentKey_DiscontinuityFlags;
extern const CFStringRef kCMIOSampleBufferAttachmentKey_NoDataMarker;
extern const CFStringRef kCMIOSampleBufferAttachmentKey_NumberOfVideoFramesInBuffer;
extern const CFStringRef kCMIOSampleBufferAttachmentKey_PulldownCadenceInfo;
extern const CFStringRef kCMIOSampleBufferAttachmentKey_SMPTETime;
CFDictionaryRef CMIOMetadataCopyAsDictionary(CFAllocatorRef, CFTypeRef keySpace, CFTypeRef key,
    CFTypeRef value, CFDictionaryRef properties);
OSStatus CMIOSampleBufferCreate(CFAllocatorRef, CMBlockBufferRef, CMFormatDescriptionRef, UInt32,
    UInt32, const CMSampleTimingInfo *, UInt32, const size_t *, uint64_t, UInt32, CMSampleBufferRef *);
OSStatus CMIOSampleBufferCreateForImageBuffer(CFAllocatorRef, CVImageBufferRef, CMVideoFormatDescriptionRef,
    const CMSampleTimingInfo *, uint64_t, UInt32, CMSampleBufferRef *);
uint64_t CMIOSampleBufferGetSequenceNumber(CMSampleBufferRef);
OSStatus CMIOUnitUtilityCreateAudioCompressionOptionsDictionary(CFAllocatorRef,
    const AudioStreamBasicDescription *, const AudioChannelLayout *, UInt32, CFPropertyListRef,
    const void *, UInt32, CFDictionaryRef *);
OSStatus CMIOUnitUtilityGetAudioCompressionOptionsDictionaryFields(CFDictionaryRef,
    AudioStreamBasicDescription *, UInt32, AudioChannelLayout *, UInt32 *, CFPropertyListRef *,
    UInt32, void *, UInt32 *);
#ifdef __cplusplus
}
#endif
