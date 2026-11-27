/* SPDX-License-Identifier: MIT -- LP64 Audio Unit public ABI. */
#pragma once
#include <CoreAudio/CoreAudio.h>
#include <CoreFoundation/CFDictionary.h>
#include <CoreFoundation/CFString.h>
typedef struct MineAudioComponent *AudioComponent;
typedef struct MineAudioUnit *AudioComponentInstance, *AudioUnit;
typedef UInt32 AudioUnitPropertyID, AudioUnitScope, AudioUnitElement, AudioUnitParameterID;
typedef UInt32 AudioUnitRenderActionFlags;
typedef float AudioUnitParameterValue;
typedef UInt32 AudioUnitParameterUnit, AudioUnitParameterOptions;
typedef struct AudioUnitParameter {
    AudioUnit mAudioUnit;
    AudioUnitParameterID mParameterID;
    AudioUnitScope mScope;
    AudioUnitElement mElement;
} AudioUnitParameter;
typedef struct AudioUnitProperty {
    AudioUnit mAudioUnit;
    AudioUnitPropertyID mPropertyID;
    AudioUnitScope mScope;
    AudioUnitElement mElement;
} AudioUnitProperty;
typedef struct AudioUnitParameterInfo {
    char name[52];
    CFStringRef unitName;
    UInt32 clumpID;
    CFStringRef cfNameString;
    AudioUnitParameterUnit unit;
    AudioUnitParameterValue minValue, maxValue, defaultValue;
    AudioUnitParameterOptions flags;
} AudioUnitParameterInfo;
#define kAudioUnitParameterFlag_CFNameRelease (1u << 4)
#define kAudioUnitParameterFlag_ExpertMode (1u << 26)
#define kAudioUnitParameterFlag_HasCFNameString (1u << 27)
#define kAudioUnitParameterFlag_IsReadable (1u << 30)
#define kAudioUnitParameterFlag_IsWritable (1u << 31)
typedef struct AudioComponentDescription {
    UInt32 componentType, componentSubType, componentManufacturer, componentFlags, componentFlagsMask;
} AudioComponentDescription;
typedef OSStatus (*AURenderCallback)(void *, AudioUnitRenderActionFlags *, const AudioTimeStamp *,
                                   UInt32, UInt32, AudioBufferList *);
typedef struct AURenderCallbackStruct { AURenderCallback inputProc; void *inputProcRefCon; } AURenderCallbackStruct;
enum {
    kAudioUnitType_Output='auou', kAudioUnitSubType_HALOutput='ahal',
    kAudioUnitManufacturer_Apple='appl',
    kAudioUnitScope_Global=0, kAudioUnitScope_Input=1, kAudioUnitScope_Output=2,
    kAudioUnitProperty_ParameterList=3, kAudioUnitProperty_ParameterInfo=4,
    kAudioUnitParameterUnit_LinearGain=14,
    kAudioUnitProperty_StreamFormat=8, kAudioUnitProperty_Latency=12,
    kAudioUnitProperty_MaximumFramesPerSlice=14, kAudioUnitProperty_AudioChannelLayout=19,
    kAudioUnitProperty_SetRenderCallback=23, kAudioOutputUnitProperty_CurrentDevice=2000,
    kHALOutputParam_Volume=14, kAudioUnitRenderAction_OutputIsSilence=16,
    kAudioUnitErr_InvalidProperty=-10879, kAudioUnitErr_InvalidParameter=-10878,
    kAudioUnitErr_InvalidElement=-10877, kAudioUnitErr_FailedInitialization=-10875,
    kAudioUnitErr_FormatNotSupported=-10868, kAudioUnitErr_Uninitialized=-10867,
    kAudioUnitErr_InvalidScope=-10866, kAudioUnitErr_PropertyNotWritable=-10865,
    kAudioUnitErr_CannotDoInCurrentContext=-10863, kAudioUnitErr_InvalidPropertyValue=-10851,
    kAudioUnitErr_Initialized=-10849
};
#ifdef __cplusplus
extern "C" {
#endif
typedef UInt32 AudioComponentInstantiationOptions;
extern const UInt32 AudioComponentsChangeFlags_AllowRoleChanges;
extern const CFStringRef kAudioComponentInstanceInvalidationNotification;
typedef OSStatus (*AudioUnitPropertyListenerProc)(void *, AudioUnit, AudioUnitPropertyID, AudioUnitScope,
                                                  AudioUnitElement);
AudioComponent AudioComponentFindNext(AudioComponent, const AudioComponentDescription *);
OSStatus AudioComponentCopyName(AudioComponent, CFStringRef *);
OSStatus AudioComponentGetDescription(AudioComponent, AudioComponentDescription *);
OSStatus AudioComponentGetVersion(AudioComponent, UInt32 *);
OSStatus AudioComponentCopyConfigurationInfo(AudioComponent, CFDictionaryRef *);
AudioComponent AudioComponentInstanceGetComponent(AudioComponentInstance);
OSStatus AudioComponentInstanceNew(AudioComponent, AudioComponentInstance *);
OSStatus AudioComponentInstanceDispose(AudioComponentInstance);
OSStatus AudioComponentInstantiate(AudioComponent, AudioComponentInstantiationOptions,
                                   void (^)(AudioComponentInstance, OSStatus));
OSStatus AudioComponentRegister(const AudioComponentDescription *, CFStringRef, UInt32, void *, UInt32);
OSStatus AudioComponentValidateWithResults(AudioComponent, CFDictionaryRef, CFDictionaryRef *);
OSStatus AudioUnitInitialize(AudioUnit);
OSStatus AudioUnitUninitialize(AudioUnit);
OSStatus AudioUnitGetPropertyInfo(AudioUnit, AudioUnitPropertyID, AudioUnitScope, AudioUnitElement, UInt32 *, Boolean *);
OSStatus AudioUnitGetProperty(AudioUnit, AudioUnitPropertyID, AudioUnitScope, AudioUnitElement, void *, UInt32 *);
OSStatus AudioUnitSetProperty(AudioUnit, AudioUnitPropertyID, AudioUnitScope, AudioUnitElement, const void *, UInt32);
OSStatus AudioUnitGetParameter(AudioUnit, AudioUnitParameterID, AudioUnitScope, AudioUnitElement, AudioUnitParameterValue *);
OSStatus AudioUnitSetParameter(AudioUnit, AudioUnitParameterID, AudioUnitScope, AudioUnitElement, AudioUnitParameterValue, UInt32);
OSStatus AudioOutputUnitStart(AudioUnit);
OSStatus AudioOutputUnitStop(AudioUnit);
OSStatus AudioUnitAddPropertyListener(AudioUnit, AudioUnitPropertyID, AudioUnitPropertyListenerProc, void *);
OSStatus AudioUnitRemovePropertyListenerWithUserData(AudioUnit, AudioUnitPropertyID, AudioUnitPropertyListenerProc,
                                                     void *);
OSStatus AudioUnitAddRenderNotify(AudioUnit, AURenderCallback, void *);
OSStatus AudioUnitRemoveRenderNotify(AudioUnit, AURenderCallback, void *);
OSStatus AudioUnitRender(AudioUnit, AudioUnitRenderActionFlags *, const AudioTimeStamp *, UInt32, UInt32,
                         AudioBufferList *);
OSStatus AudioUnitReset(AudioUnit, AudioUnitScope, AudioUnitElement);
#ifdef __cplusplus
}
#endif
