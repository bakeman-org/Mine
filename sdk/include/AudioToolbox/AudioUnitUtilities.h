/* SPDX-License-Identifier: MIT */
#pragma once
#include <AudioUnit/AudioUnit.h>
#include <CoreFoundation/CFRunLoop.h>
#include <stdint.h>
#if __has_feature(blocks) && __has_include(<dispatch/dispatch.h>)
#include <dispatch/dispatch.h>
#define MINE_AUDIOUNIT_DISPATCH_DECLARATIONS 1
#endif

typedef struct AUListenerBase *AUParameterListenerRef;
typedef AUParameterListenerRef AUEventListenerRef;
typedef UInt32 AudioUnitEventType;
enum {
    kAudioUnitEvent_ParameterValueChange = 0,
    kAudioUnitEvent_BeginParameterChangeGesture = 1,
    kAudioUnitEvent_EndParameterChangeGesture = 2,
    kAudioUnitEvent_PropertyChange = 3,
    kAUParameterListener_AnyParameter = 0xffffffffu,
};
typedef struct AudioUnitEvent {
    AudioUnitEventType mEventType;
    union {
        AudioUnitParameter mParameter;
        AudioUnitProperty mProperty;
    } mArgument;
} AudioUnitEvent;

typedef void (*AUParameterListenerProc)(void *, void *, const AudioUnitParameter *,
                                        AudioUnitParameterValue);
typedef void (*AUEventListenerProc)(void *, void *, const AudioUnitEvent *, uint64_t,
                                    AudioUnitParameterValue);

#ifdef __cplusplus
extern "C" {
#endif
OSStatus AUListenerCreate(AUParameterListenerProc, void *, CFRunLoopRef, CFStringRef, float,
                          AUParameterListenerRef *);
OSStatus AUEventListenerCreate(AUEventListenerProc, void *, CFRunLoopRef, CFStringRef,
                               float, float, AUEventListenerRef *);
#ifdef MINE_AUDIOUNIT_DISPATCH_DECLARATIONS
typedef void (^AUParameterListenerBlock)(void *, const AudioUnitParameter *, AudioUnitParameterValue);
typedef void (^AUEventListenerBlock)(void *, const AudioUnitEvent *, uint64_t, AudioUnitParameterValue);
OSStatus AUListenerCreateWithDispatchQueue(AUParameterListenerRef *, float, dispatch_queue_t,
                                           AUParameterListenerBlock);
OSStatus AUEventListenerCreateWithDispatchQueue(AUEventListenerRef *, float, float,
                                                dispatch_queue_t, AUEventListenerBlock);
#endif
OSStatus AUListenerDispose(AUParameterListenerRef);
OSStatus AUListenerAddParameter(AUParameterListenerRef, void *, const AudioUnitParameter *);
OSStatus AUListenerRemoveParameter(AUParameterListenerRef, void *, const AudioUnitParameter *);
OSStatus AUEventListenerAddEventType(AUEventListenerRef, void *, const AudioUnitEvent *);
OSStatus AUEventListenerRemoveEventType(AUEventListenerRef, void *, const AudioUnitEvent *);
OSStatus AUEventListenerNotify(AUEventListenerRef, void *, const AudioUnitEvent *);
OSStatus AUParameterListenerNotify(AUParameterListenerRef, void *, const AudioUnitParameter *);
OSStatus AUParameterSet(AUParameterListenerRef, void *, const AudioUnitParameter *,
                        AudioUnitParameterValue, UInt32);
AudioUnitParameterValue AUParameterValueFromLinear(float, const AudioUnitParameter *);
float AUParameterValueToLinear(AudioUnitParameterValue, const AudioUnitParameter *);
#ifdef __cplusplus
}
#endif
