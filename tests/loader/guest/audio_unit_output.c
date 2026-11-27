/* SPDX-License-Identifier: MIT */
#include <AudioUnit/AudioUnit.h>
#include <CoreFoundation/CoreFoundation.h>
#include <math.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
#define CHECK(x) do { if(!(x)){fprintf(stderr,"audio probe failed at %d: %s\n",__LINE__,#x);return 1;} } while(0)
static pthread_t main_thread;
static unsigned long samples;
static unsigned callbacks, wrong_thread, notifications;
static OSStatus render(void *user,AudioUnitRenderActionFlags *flags,const AudioTimeStamp *stamp,
                       UInt32 bus,UInt32 frames,AudioBufferList *data) {
    (void)user;(void)flags;(void)bus;
    if(pthread_equal(pthread_self(),main_thread))__atomic_add_fetch(&wrong_thread,1,__ATOMIC_SEQ_CST);
    if(!(stamp->mFlags&kAudioTimeStampHostTimeValid))return -1;
    float *out=data->mBuffers[0].mData;
    for(UInt32 i=0;i<frames;i++,samples++)out[2*i]=out[2*i+1]=.2f*sinf(2*3.14159265358979323846*997*samples/32000);
    __atomic_add_fetch(&callbacks,1,__ATOMIC_SEQ_CST);return 0;
}
static OSStatus devices_changed(AudioObjectID object,UInt32 count,const AudioObjectPropertyAddress *addresses,void *user) {
    (void)object;(void)count;(void)addresses;(void)user;
    __atomic_add_fetch(&notifications,1,__ATOMIC_SEQ_CST);return 0;
}
int main(void) {
    main_thread=pthread_self();
    int32_t value=17,other=17,result=0;
    CFNumberRef a=CFNumberCreate(NULL,kCFNumberSInt32Type,&value),b=CFNumberCreate(NULL,kCFNumberIntType,&other);
    CHECK(a && b && CFNumberGetValue(a,kCFNumberSInt32Type,&result) && result==value);
    CFMutableArrayRef list=CFArrayCreateMutable(NULL,0,&kCFTypeArrayCallBacks);CHECK(list);
    CFArrayAppendValue(list,a);CFRelease(a);
    CHECK(CFArrayGetCount(list)==1 && CFArrayContainsValue(list,CFRangeMake(0,1),b));
    CFArrayRef copy=CFArrayCreateCopy(NULL,list);CFRelease(list);CHECK(copy && CFArrayContainsValue(copy,CFRangeMake(0,1),b));
    CFRelease(b);CFRelease(copy);
    const void *raw[]={(const void *)7,(const void *)9};
    copy=CFArrayCreate(NULL,raw,2,NULL);CHECK(copy && CFArrayGetValueAtIndex(copy,1)==raw[1] && CFArrayContainsValue(copy,CFRangeMake(0,2),raw[0]));CFRelease(copy);
    AudioObjectPropertyAddress devices={kAudioHardwarePropertyDevices,kAudioObjectPropertyScopeGlobal,0};
    CHECK(!AudioObjectAddPropertyListener(1,&devices,devices_changed,NULL));
    AudioObjectPropertyAddress address={kAudioHardwarePropertyDefaultOutputDevice,kAudioObjectPropertyScopeGlobal,0};
    UInt32 size=sizeof(AudioDeviceID);AudioDeviceID device=0;CHECK(!AudioObjectGetPropertyData(1,&address,0,NULL,&size,&device) && device);
    AudioComponentDescription desc={kAudioUnitType_Output,kAudioUnitSubType_HALOutput,kAudioUnitManufacturer_Apple,0,0};
    AudioComponent component=AudioComponentFindNext(NULL,&desc);CHECK(component && !AudioComponentFindNext(component,&desc));
    AudioUnit unit=NULL;CHECK(!AudioComponentInstanceNew(component,&unit));
    CHECK(!AudioUnitSetProperty(unit,kAudioOutputUnitProperty_CurrentDevice,kAudioUnitScope_Global,0,&device,sizeof(device)));
    AudioStreamBasicDescription format={32000,kAudioFormatLinearPCM,kAudioFormatFlagIsFloat|kAudioFormatFlagIsPacked,8,1,8,2,32,0};
    CHECK(!AudioUnitSetProperty(unit,kAudioUnitProperty_StreamFormat,kAudioUnitScope_Input,0,&format,sizeof(format)));
    AURenderCallbackStruct callback={render,NULL};
    CHECK(!AudioUnitSetProperty(unit,kAudioUnitProperty_SetRenderCallback,kAudioUnitScope_Input,0,&callback,sizeof(callback)));
    CHECK(!AudioUnitSetParameter(unit,kHALOutputParam_Volume,kAudioUnitScope_Global,0,.25f,0));
    CHECK(!AudioUnitInitialize(unit));CHECK(!AudioOutputUnitStart(unit));
    puts("audio probe ready");fflush(stdout);
    usleep(1200000);CHECK(!AudioOutputUnitStop(unit));
    unsigned stopped=__atomic_load_n(&callbacks,__ATOMIC_SEQ_CST);usleep(100000);
    CHECK(stopped>50 && !wrong_thread && __atomic_load_n(&callbacks,__ATOMIC_SEQ_CST)==stopped);
    CHECK(!AudioOutputUnitStart(unit));usleep(200000);CHECK(!AudioOutputUnitStop(unit));
    CHECK(!AudioUnitUninitialize(unit));CHECK(!AudioComponentInstanceDispose(unit));
    if(getenv("MINE_AUDIO_EXPECT_HOTPLUG"))for(unsigned i=0;i<30 && !__atomic_load_n(&notifications,__ATOMIC_SEQ_CST);i++)usleep(100000);
    CHECK(!AudioObjectRemovePropertyListener(1,&devices,devices_changed,NULL));
    if(getenv("MINE_AUDIO_EXPECT_HOTPLUG"))CHECK(notifications);
    printf("audio unit output: callbacks=%u samples=%lu hotplug=%u guest_thread=ok restart=ok\n",callbacks,samples,notifications);
    return 0;
}
