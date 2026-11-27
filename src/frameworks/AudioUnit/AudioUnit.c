/* SPDX-License-Identifier: MIT
 * HAL output backed by Mine's host PCM stream. Render callbacks always execute
 * on a Darwin pthread, so guest TLS and Objective-C runtime state stay valid.
 */
#include <AudioUnit/AudioUnit.h>
#include <CoreFoundation/CFDictionary.h>
#include <mach/mach_time.h>
#include <math.h>
#include <mine/sound_abi.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include "MineAudioUnit.h"

struct MineAudioComponent {
    AudioComponentDescription description;
    CFStringRef name;
    UInt32 version;
};
static struct MineAudioComponent output_component = {
    .description={kAudioUnitType_Output,kAudioUnitSubType_HALOutput,kAudioUnitManufacturer_Apple,0,0},
    .name=CFSTR("HAL Output"),
    .version=0x00010000u
};
static _Atomic(MineAudioUnitObserver) unit_observer;
void mine_audio_unit_set_observer(MineAudioUnitObserver observer) {
    atomic_store(&unit_observer, observer);
}
static void property_changed(AudioUnit unit, UInt32 id, UInt32 scope, UInt32 element) {
    MineAudioUnitObserver observer = atomic_load(&unit_observer);
    if (observer) {
        const AudioUnitProperty property = {unit, id, scope, element};
        observer(unit, &property);
    }
}
const UInt32 AudioComponentsChangeFlags_AllowRoleChanges = 1;
const CFStringRef kAudioComponentInstanceInvalidationNotification =
    CFSTR("kAudioComponentInstanceInvalidationNotification");
struct MineAudioUnit {
    pthread_mutex_t lock;
    pthread_t thread;
    AudioDeviceID device;
    AudioStreamBasicDescription format;
    AURenderCallbackStruct callback;
    AudioChannelLayout *layout;
    UInt32 layout_size, maximum_frames;
    float volume;
    int initialized, running, joinable;
    uintptr_t stream;
};
static void native_format(AudioStreamBasicDescription *f, const mine_sound_device_info *i) {
    memset(f,0,sizeof(*f));
    f->mSampleRate=i->sample_rate;f->mFormatID=kAudioFormatLinearPCM;
    f->mFormatFlags=kAudioFormatFlagIsFloat|kAudioFormatFlagIsPacked;
    f->mFramesPerPacket=1;f->mChannelsPerFrame=i->channels;f->mBitsPerChannel=32;
    f->mBytesPerFrame=f->mBytesPerPacket=4*i->channels;
}
static int valid_format(const AudioStreamBasicDescription *f) {
    return isfinite(f->mSampleRate) && f->mSampleRate>=8000 && f->mSampleRate<=384000 &&
        f->mSampleRate==(UInt32)f->mSampleRate && f->mFormatID==kAudioFormatLinearPCM &&
        f->mFormatFlags==(kAudioFormatFlagIsFloat|kAudioFormatFlagIsPacked) &&
        f->mChannelsPerFrame>=1 && f->mChannelsPerFrame<=32 && f->mBitsPerChannel==32 &&
        f->mFramesPerPacket==1 && f->mBytesPerFrame==4*f->mChannelsPerFrame &&
        f->mBytesPerPacket==f->mBytesPerFrame;
}
static int is_output(AudioComponent c) {
    return c==&output_component;
}
OSStatus AudioComponentCopyName(AudioComponent c, CFStringRef *name) {
    if(!is_output(c) || !name) return kAudioUnitErr_InvalidParameter;
    *name=(CFStringRef)CFRetain(c->name);
    return 0;
}
OSStatus AudioComponentGetDescription(AudioComponent c, AudioComponentDescription *d) {
    if(!is_output(c) || !d) return kAudioUnitErr_InvalidParameter;
    *d=c->description;
    return 0;
}
OSStatus AudioComponentGetVersion(AudioComponent component, UInt32 *version) {
    if(!is_output(component) || !version) return kAudioUnitErr_InvalidParameter;
    *version=component->version;
    return 0;
}
OSStatus AudioComponentCopyConfigurationInfo(AudioComponent c, CFDictionaryRef *info) {
    if(!is_output(c) || !info) return kAudioUnitErr_InvalidParameter;
    *info=CFDictionaryCreate(NULL,NULL,NULL,0,NULL,NULL);
    return *info?0:kAudioUnitErr_FailedInitialization;
}
AudioComponent AudioComponentInstanceGetComponent(AudioComponentInstance u) {
    return u?(AudioComponent)&output_component:NULL;
}
OSStatus AudioComponentInstantiate(AudioComponent c, AudioComponentInstantiationOptions options,
                                   void (^done)(AudioComponentInstance, OSStatus)) {
    (void)options;
    AudioComponentInstance unit=NULL;
    OSStatus status=AudioComponentInstanceNew(c,&unit);
    if(done) done(unit,status);
    return 0;
}
OSStatus AudioComponentRegister(const AudioComponentDescription *d, CFStringRef name, UInt32 version, void *factory, UInt32 flags) {
    (void)d;(void)name;(void)version;(void)factory;(void)flags;
    return kAudioUnitErr_CannotDoInCurrentContext;
}
OSStatus AudioComponentValidateWithResults(AudioComponent c, CFDictionaryRef options, CFDictionaryRef *results) {
    (void)options;
    if(!is_output(c)) return kAudioUnitErr_InvalidParameter;
    if(results) *results=NULL;
    return kAudioUnitErr_CannotDoInCurrentContext;
}
AudioComponent AudioComponentFindNext(AudioComponent previous,const AudioComponentDescription *d) {
    AudioComponentDescription supported=output_component.description;
    if(previous || !d || (d->componentType && d->componentType!=supported.componentType) ||
       (d->componentSubType && d->componentSubType!=supported.componentSubType) ||
       (d->componentManufacturer && d->componentManufacturer!=supported.componentManufacturer) ||
       ((d->componentFlags ^ supported.componentFlags) & d->componentFlagsMask))return NULL;
    return &output_component;
}
OSStatus AudioComponentInstanceNew(AudioComponent c,AudioComponentInstance *out) {
    if(c!=(AudioComponent)&output_component || !out)return kAudioUnitErr_InvalidParameter;
    *out=NULL;
    AudioUnit u=calloc(1,sizeof(*u));if(!u)return kAudioUnitErr_FailedInitialization;
    if(pthread_mutex_init(&u->lock,NULL)){free(u);return kAudioUnitErr_FailedInitialization;}
    u->volume=1;u->maximum_frames=4096;
    mine_sound_device_info info;
    if(mine_sound_default(&u->device)!=MINE_SOUND_OK || !u->device ||
       mine_sound_info(u->device,&info)!=MINE_SOUND_OK){pthread_mutex_destroy(&u->lock);free(u);return kAudioUnitErr_FailedInitialization;}
    native_format(&u->format,&info);
    *out=u;return 0;
}
static OSStatus property_info(AudioUnit u,UInt32 p,UInt32 scope,UInt32 element,UInt32 *size,Boolean *writable) {
    if(!u)return kAudioUnitErr_InvalidParameter;
    if(p!=kAudioUnitProperty_ParameterInfo && element)return kAudioUnitErr_InvalidElement;
    Boolean w=0;UInt32 n=0;
    switch(p) {
    case kAudioUnitProperty_ParameterList:
        if(scope!=kAudioUnitScope_Global)return kAudioUnitErr_InvalidScope;
        n=sizeof(AudioUnitParameterID);break;
    case kAudioUnitProperty_ParameterInfo:
        if(scope!=kAudioUnitScope_Global)return kAudioUnitErr_InvalidScope;
        if(element!=kHALOutputParam_Volume)return kAudioUnitErr_InvalidParameter;
        n=sizeof(AudioUnitParameterInfo);break;
    case kAudioOutputUnitProperty_CurrentDevice:
        if(scope!=kAudioUnitScope_Global)return kAudioUnitErr_InvalidScope;
        n=sizeof(u->device);w=1;break;
    case kAudioUnitProperty_StreamFormat:
        if(scope!=kAudioUnitScope_Input && scope!=kAudioUnitScope_Output)return kAudioUnitErr_InvalidScope;
        n=sizeof(u->format);w=scope==kAudioUnitScope_Input;break;
    case kAudioUnitProperty_SetRenderCallback:
        if(scope!=kAudioUnitScope_Input)return kAudioUnitErr_InvalidScope;
        n=sizeof(u->callback);w=1;break;
    case kAudioUnitProperty_MaximumFramesPerSlice:
        if(scope!=kAudioUnitScope_Global)return kAudioUnitErr_InvalidScope;
        n=sizeof(u->maximum_frames);w=1;break;
    case kAudioUnitProperty_Latency:
        if(scope!=kAudioUnitScope_Global)return kAudioUnitErr_InvalidScope;
        n=sizeof(double);break;
    case kAudioUnitProperty_AudioChannelLayout:
        if(scope!=kAudioUnitScope_Input)return kAudioUnitErr_InvalidScope;
        n=u->layout_size?u->layout_size:12;w=1;break;
    case kAudioDevicePropertyPreferredChannelLayout: {
        if(scope!=kAudioUnitScope_Output)return kAudioUnitErr_InvalidScope;
        AudioObjectPropertyAddress a={p,kAudioObjectPropertyScopeOutput,0};
        UInt32 bytes=0;OSStatus status=AudioObjectGetPropertyDataSize(u->device,&a,0,NULL,&bytes);
        if(!status && size)*size=bytes;
        if(writable)*writable=0;
        return status;
    }
    default:return kAudioUnitErr_InvalidProperty;
    }
    if(size)*size=n;if(writable)*writable=w;return 0;
}
OSStatus AudioUnitGetPropertyInfo(AudioUnit u,UInt32 p,UInt32 scope,UInt32 element,UInt32 *size,Boolean *writable) {
    return property_info(u,p,scope,element,size,writable);
}
OSStatus AudioUnitGetProperty(AudioUnit u,UInt32 p,UInt32 scope,UInt32 element,void *data,UInt32 *size) {
    UInt32 needed=0;OSStatus e=property_info(u,p,scope,element,&needed,NULL);
    if(e)return e;
    if(!data || !size || *size<needed)return kAudioUnitErr_InvalidParameter;
    switch(p) {
    case kAudioUnitProperty_ParameterList: {
        const AudioUnitParameterID parameter = kHALOutputParam_Volume;
        memcpy(data, &parameter, sizeof(parameter));
        break;
    }
    case kAudioUnitProperty_ParameterInfo: {
        CFStringRef name = CFStringCreateWithCString(NULL, "Volume", kCFStringEncodingUTF8);
        if (!name) return kAudioUnitErr_FailedInitialization;
        const AudioUnitParameterInfo info = {
            .cfNameString = name, .unit = kAudioUnitParameterUnit_LinearGain,
            .minValue = 0, .maxValue = 1, .defaultValue = 1,
            .flags = kAudioUnitParameterFlag_IsReadable | kAudioUnitParameterFlag_IsWritable |
                     kAudioUnitParameterFlag_HasCFNameString | kAudioUnitParameterFlag_CFNameRelease
        };
        memcpy(data, &info, sizeof(info));
        break;
    }
    case kAudioOutputUnitProperty_CurrentDevice:memcpy(data,&u->device,needed);break;
    case kAudioUnitProperty_StreamFormat:
        if(scope==kAudioUnitScope_Input)memcpy(data,&u->format,needed);
        else {mine_sound_device_info i;if(mine_sound_info(u->device,&i))return kAudioUnitErr_FailedInitialization;native_format(data,&i);}break;
    case kAudioUnitProperty_SetRenderCallback:memcpy(data,&u->callback,needed);break;
    case kAudioUnitProperty_MaximumFramesPerSlice:memcpy(data,&u->maximum_frames,needed);break;
    case kAudioUnitProperty_AudioChannelLayout:
        if(u->layout)memcpy(data,u->layout,needed);
        else {AudioChannelLayout l={.mChannelLayoutTag=u->format.mChannelsPerFrame==1?kAudioChannelLayoutTag_Mono:kAudioChannelLayoutTag_Stereo};memcpy(data,&l,needed);}break;
    case kAudioDevicePropertyPreferredChannelLayout: {
        AudioObjectPropertyAddress a={p,kAudioObjectPropertyScopeOutput,0};
        return AudioObjectGetPropertyData(u->device,&a,0,NULL,size,data);
    }
    case kAudioUnitProperty_Latency: {
        mine_sound_device_info i;if(mine_sound_info(u->device,&i))return kAudioUnitErr_FailedInitialization;
        double seconds=0.04+(double)i.latency_frames/i.sample_rate;memcpy(data,&seconds,sizeof(seconds));break;
    }
    }
    *size=needed;return 0;
}
OSStatus AudioUnitSetProperty(AudioUnit u,UInt32 p,UInt32 scope,UInt32 element,const void *data,UInt32 size) {
    UInt32 needed=0;Boolean writable=0;OSStatus e=property_info(u,p,scope,element,&needed,&writable);
    if(e)return e;if(!writable)return kAudioUnitErr_PropertyNotWritable;
    if(!data)return kAudioUnitErr_InvalidParameter;
    if(u->initialized)return kAudioUnitErr_Initialized;
    if(p==kAudioUnitProperty_AudioChannelLayout) {
        if(size<12 || ((const AudioChannelLayout *)data)->mNumberChannelDescriptions>(size-12)/sizeof(AudioChannelDescription))return kAudioUnitErr_InvalidPropertyValue;
        AudioChannelLayout *copy=malloc(size);if(!copy)return kAudioUnitErr_FailedInitialization;
        memcpy(copy,data,size);free(u->layout);u->layout=copy;u->layout_size=size;
        property_changed(u, p, scope, element);
        return 0;
    }
    if(size!=needed)return kAudioUnitErr_InvalidParameter;
    switch(p) {
    case kAudioOutputUnitProperty_CurrentDevice: {
        AudioDeviceID d;memcpy(&d,data,sizeof(d));mine_sound_device_info info;
        if(mine_sound_info(d,&info))return kAudioUnitErr_InvalidPropertyValue;
        u->device=d;break;
    }
    case kAudioUnitProperty_StreamFormat:
        if(!valid_format(data))return kAudioUnitErr_FormatNotSupported;
        memcpy(&u->format,data,size);break;
    case kAudioUnitProperty_SetRenderCallback:memcpy(&u->callback,data,size);break;
    case kAudioUnitProperty_MaximumFramesPerSlice: {
        UInt32 n;memcpy(&n,data,sizeof(n));if(!n || n>65536)return kAudioUnitErr_InvalidPropertyValue;
        u->maximum_frames=n;break;
    }
    }
    property_changed(u, p, scope, element);
    return 0;
}
OSStatus AudioUnitInitialize(AudioUnit u) {
    if(!u)return kAudioUnitErr_InvalidParameter;
    if(u->initialized)return 0;
    mine_sound_device_info i;
    if(!valid_format(&u->format) || !u->callback.inputProc || mine_sound_info(u->device,&i))return kAudioUnitErr_FailedInitialization;
    u->initialized=1;return 0;
}
static void *render(void *arg) {
    AudioUnit u=arg;UInt32 maximum=u->maximum_frames<512?u->maximum_frames:512;
    float *samples=malloc(maximum*u->format.mBytesPerFrame);if(!samples)return NULL;
    mach_timebase_info_data_t timebase;mach_timebase_info(&timebase);
    double sample_time=0;
    for(;;) {
        uint64_t writable=0;
        if(mine_sound_control(u->stream,MINE_SOUND_RENDER_WINDOW,maximum,&writable))break;
        pthread_mutex_lock(&u->lock);int running=u->running;float volume=u->volume;pthread_mutex_unlock(&u->lock);
        if(!running)break;
        UInt32 frames=(UInt32)writable,bytes=frames*u->format.mBytesPerFrame;
        uint64_t latency=0;mine_sound_latency(u->stream,&latency);
        AudioTimeStamp stamp={.mSampleTime=sample_time,
            .mHostTime=mach_absolute_time()+latency*1000*timebase.denom/timebase.numer,
            .mRateScalar=1,.mFlags=kAudioTimeStampSampleTimeValid|kAudioTimeStampHostTimeValid};
        AudioBufferList list={.mNumberBuffers=1,.mBuffers={{u->format.mChannelsPerFrame,bytes,samples}}};
        AudioUnitRenderActionFlags flags=0;memset(samples,0,bytes);
        if(u->callback.inputProc(u->callback.inputProcRefCon,&flags,&stamp,0,frames,&list))break;
        if(list.mNumberBuffers!=1 || list.mBuffers[0].mNumberChannels!=u->format.mChannelsPerFrame ||
           list.mBuffers[0].mDataByteSize<bytes || !list.mBuffers[0].mData)break;
        if(list.mBuffers[0].mData!=samples)memcpy(samples,list.mBuffers[0].mData,bytes);
        if(flags&kAudioUnitRenderAction_OutputIsSilence)memset(samples,0,bytes);
        else if(volume!=1)for(UInt32 n=0;n<bytes/sizeof(float);n++)samples[n]*=volume;
        if(mine_sound_write(u->stream,samples,bytes))break;
        sample_time+=frames;
    }
    free(samples);pthread_mutex_lock(&u->lock);u->running=0;pthread_mutex_unlock(&u->lock);return NULL;
}
OSStatus AudioOutputUnitStart(AudioUnit u) {
    if(!u)return kAudioUnitErr_InvalidParameter;
    if(!u->initialized)return kAudioUnitErr_Uninitialized;
    if(u->joinable)return u->running?0:kAudioUnitErr_CannotDoInCurrentContext;
    if(mine_sound_open(u->device,(UInt32)u->format.mSampleRate,u->format.mChannelsPerFrame,&u->stream))return kAudioUnitErr_FailedInitialization;
    u->running=1;
    if(pthread_create(&u->thread,NULL,render,u)) {u->running=0;mine_sound_close(u->stream);u->stream=0;return kAudioUnitErr_FailedInitialization;}
    u->joinable=1;return 0;
}
OSStatus AudioOutputUnitStop(AudioUnit u) {
    if(!u)return kAudioUnitErr_InvalidParameter;
    if(!u->joinable)return 0;
    if(pthread_equal(pthread_self(),u->thread))return kAudioUnitErr_CannotDoInCurrentContext;
    pthread_mutex_lock(&u->lock);u->running=0;pthread_mutex_unlock(&u->lock);
    mine_sound_cancel(u->stream);
    pthread_join(u->thread,NULL);u->joinable=0;mine_sound_close(u->stream);u->stream=0;return 0;
}
OSStatus AudioUnitUninitialize(AudioUnit u) {
    OSStatus e=AudioOutputUnitStop(u);if(!e)u->initialized=0;return e;
}
OSStatus AudioComponentInstanceDispose(AudioComponentInstance u) {
    OSStatus e=AudioUnitUninitialize(u);if(e)return e;
    MineAudioUnitObserver observer = atomic_load(&unit_observer);
    if (observer) observer(u, NULL);
    pthread_mutex_destroy(&u->lock);free(u->layout);free(u);return 0;
}
static OSStatus parameter_status(AudioUnit u, UInt32 p, UInt32 scope, UInt32 element) {
    if (!u || p != kHALOutputParam_Volume) return kAudioUnitErr_InvalidParameter;
    if (scope != kAudioUnitScope_Global) return kAudioUnitErr_InvalidScope;
    if (element) return kAudioUnitErr_InvalidElement;
    return 0;
}
OSStatus AudioUnitGetParameter(AudioUnit u, UInt32 p, UInt32 scope, UInt32 element, float *out) {
    if (!out) return kAudioUnitErr_InvalidParameter;
    OSStatus status = parameter_status(u, p, scope, element);
    if (status) return status;
    pthread_mutex_lock(&u->lock);
    *out = u->volume;
    pthread_mutex_unlock(&u->lock);
    return 0;
}
OSStatus AudioUnitSetParameter(AudioUnit u,UInt32 p,UInt32 scope,UInt32 element,float value,UInt32 offset) {
    OSStatus status = parameter_status(u, p, scope, element);
    if (status) return status;
    if(!isfinite(value) || value<0 || value>1 || offset)return kAudioUnitErr_InvalidParameter;
    pthread_mutex_lock(&u->lock);u->volume=value;pthread_mutex_unlock(&u->lock);return 0;
}
OSStatus AudioUnitAddPropertyListener(AudioUnit u, AudioUnitPropertyID p, AudioUnitPropertyListenerProc proc, void *data) {
    (void)p;(void)proc;(void)data;
    return u?0:kAudioUnitErr_InvalidParameter;
}
OSStatus AudioUnitRemovePropertyListenerWithUserData(AudioUnit u, AudioUnitPropertyID p, AudioUnitPropertyListenerProc proc, void *data) {
    (void)p;(void)proc;(void)data;
    return u?0:kAudioUnitErr_InvalidParameter;
}
OSStatus AudioUnitAddRenderNotify(AudioUnit u, AURenderCallback proc, void *data) {
    (void)proc;(void)data;
    return u?0:kAudioUnitErr_InvalidParameter;
}
OSStatus AudioUnitRemoveRenderNotify(AudioUnit u, AURenderCallback proc, void *data) {
    (void)proc;(void)data;
    return u?0:kAudioUnitErr_InvalidParameter;
}
OSStatus AudioUnitRender(AudioUnit u, AudioUnitRenderActionFlags *flags, const AudioTimeStamp *stamp, UInt32 bus, UInt32 frames, AudioBufferList *list) {
    if(!u || !stamp || !list) return kAudioUnitErr_InvalidParameter;
    if(!u->initialized) return kAudioUnitErr_Uninitialized;
    if(!u->callback.inputProc) return kAudioUnitErr_CannotDoInCurrentContext;
    AudioUnitRenderActionFlags local=0;
    if(!flags) flags=&local;
    return u->callback.inputProc(u->callback.inputProcRefCon, flags, stamp, bus, frames, list);
}
OSStatus AudioUnitReset(AudioUnit u, AudioUnitScope scope, AudioUnitElement element) {
    (void)scope;(void)element;
    return u?0:kAudioUnitErr_InvalidParameter;
}
