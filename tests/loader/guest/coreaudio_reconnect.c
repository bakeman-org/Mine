/* SPDX-License-Identifier: MIT -- same-guest private Pulse offline/reconnect probe. */
#include <CoreAudio/CoreAudio.h>
#include <CoreFoundation/CFString.h>
#include <pthread.h>
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#define REQUIRE(v) do {if(!(v)){fprintf(stderr,"coreaudio-reconnect:%d:%s\n",__LINE__,#v);return 1;}}while(0)
static AudioObjectPropertyAddress devices={kAudioHardwarePropertyDevices,kAudioObjectPropertyScopeGlobal,0};
static pthread_mutex_t lock=PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t changed=PTHREAD_COND_INITIALIZER;
static pthread_t main_thread;
static unsigned online,offline,bad_callback;
static int callback_context;
static OSStatus notification(AudioObjectID object,UInt32 count,const AudioObjectPropertyAddress *addresses,void *user) {
    UInt32 size=0;OSStatus status=AudioObjectGetPropertyDataSize(1,&devices,0,NULL,&size);
    pthread_mutex_lock(&lock);
    if(object!=1 || count!=1 || !addresses || memcmp(addresses,&devices,sizeof(devices)) ||
       user!=&callback_context || pthread_equal(pthread_self(),main_thread))++bad_callback;
    if(!status) {
        if(size>=sizeof(AudioDeviceID) && size%sizeof(AudioDeviceID)==0)++online;
        else if(size)++bad_callback;
    }
    else if(status==kAudioHardwareNotRunningError)++offline;
    else ++bad_callback;
    pthread_cond_broadcast(&changed);pthread_mutex_unlock(&lock);return 0;
}
static int wait_notification(unsigned expected_online,unsigned expected_offline) {
    struct timespec end;REQUIRE(!clock_gettime(CLOCK_REALTIME,&end));end.tv_sec+=10;
    pthread_mutex_lock(&lock);int error=0;
    while(!bad_callback && (online<expected_online || offline<expected_offline) && !error)
        error=pthread_cond_timedwait(&changed,&lock,&end);
    unsigned o=online,f=offline,b=bad_callback;pthread_mutex_unlock(&lock);
    REQUIRE(!error && !b && o>=expected_online && f>=expected_offline);return 0;
}
static int command(const char *name) {
    char input[32];REQUIRE(fgets(input,sizeof(input),stdin));input[strcspn(input,"\r\n")]=0;
    REQUIRE(!strcmp(input,name));return 0;
}
static int real_device(void) {
    UInt32 size=0;REQUIRE(!AudioObjectGetPropertyDataSize(1,&devices,0,NULL,&size));
    REQUIRE(size==sizeof(AudioDeviceID));AudioDeviceID device=0;
    REQUIRE(!AudioObjectGetPropertyData(1,&devices,0,NULL,&size,&device) && device>1);
    AudioObjectPropertyAddress name={kAudioObjectPropertyName,kAudioObjectPropertyScopeGlobal,0};
    CFStringRef value=NULL;size=sizeof(value);
    REQUIRE(!AudioObjectGetPropertyData(device,&name,0,NULL,&size,&value));
    char text[128];REQUIRE(value && CFStringGetCString(value,text,sizeof(text),kCFStringEncodingUTF8));CFRelease(value);
    REQUIRE(!strcmp(text,"Mine private reconnect sink"));
    printf("device:%u name:%s\n",device,text);fflush(stdout);return 0;
}
int main(void) {
    main_thread=pthread_self();Boolean settable=17;
    Boolean has=AudioObjectHasProperty(1,&devices);
    OSStatus metadata=AudioObjectIsPropertySettable(1,&devices,&settable);
    OSStatus added=AudioObjectAddPropertyListener(1,&devices,notification,&callback_context);
    printf("offline-metadata:has=%u settable-status=%d settable=%u add=%d\n",has,(int)metadata,settable,(int)added);fflush(stdout);
    REQUIRE(has && !metadata && !settable && !added);
    AudioObjectPropertyAddress unknown={0x74657374,kAudioObjectPropertyScopeGlobal,0};
    REQUIRE(!AudioObjectHasProperty(1,&unknown));settable=17;
    REQUIRE(AudioObjectIsPropertySettable(1,&unknown,&settable)==kAudioHardwareUnknownPropertyError && settable==17);
    unknown=devices;unknown.mScope=kAudioObjectPropertyScopeInput;REQUIRE(!AudioObjectHasProperty(1,&unknown));
    unknown=devices;unknown.mElement=1;REQUIRE(!AudioObjectHasProperty(1,&unknown));
    REQUIRE(!AudioObjectHasProperty(0,&devices) && !AudioObjectHasProperty(1,NULL));
    for(unsigned i=0;i<2;i++) {
        AudioObjectPropertyAddress known={i?kAudioHardwarePropertyRunLoop:kAudioHardwarePropertyDefaultOutputDevice,kAudioObjectPropertyScopeGlobal,0};
        settable=17;REQUIRE(AudioObjectHasProperty(1,&known));
        REQUIRE(!AudioObjectIsPropertySettable(1,&known,&settable) && settable==(i?1:0));
    }
    UInt32 size=0x11223344;REQUIRE(AudioObjectGetPropertyDataSize(1,&devices,0,NULL,&size)==kAudioHardwareNotRunningError && size==0x11223344);
    AudioDeviceID canary=0x55667788;size=sizeof(canary);
    REQUIRE(AudioObjectGetPropertyData(1,&devices,0,NULL,&size,&canary)==kAudioHardwareNotRunningError && canary==0x55667788 && size==sizeof(canary));
    puts("listener ready offline");fflush(stdout);
    REQUIRE(!command("online1"));REQUIRE(!wait_notification(1,0));REQUIRE(!real_device());
    puts("online1 callback and enumeration");fflush(stdout);
    REQUIRE(!command("offline"));REQUIRE(!wait_notification(1,1));
    size=0;REQUIRE(AudioObjectGetPropertyDataSize(1,&devices,0,NULL,&size)==kAudioHardwareNotRunningError);
    puts("offline callback and real error");fflush(stdout);
    REQUIRE(!command("online2"));REQUIRE(!wait_notification(2,1));REQUIRE(!real_device());
    REQUIRE(!AudioObjectRemovePropertyListener(1,&devices,notification,&callback_context));
    puts("coreaudio-reconnect:offline metadata real callbacks online offline restart devices remove");return 0;
}
