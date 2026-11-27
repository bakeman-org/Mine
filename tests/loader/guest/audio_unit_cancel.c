/* SPDX-License-Identifier: MIT -- Stop cancels a blocked, publicly configured AudioUnit. */
#include <AudioUnit/AudioUnit.h>
#include <pthread.h>
#include <math.h>
#include <stdio.h>
#include <string.h>
#include <stdlib.h>
#include <time.h>
#define CHECK(v) do {if(!(v)){fprintf(stderr,"audio-unit-cancel:%d:%s\n",__LINE__,#v);return 1;}}while(0)
static pthread_t main_thread;
static unsigned callbacks,wrong_thread;
static unsigned long frames;
static OSStatus render(void *context,AudioUnitRenderActionFlags *flags,const AudioTimeStamp *stamp,UInt32 bus,UInt32 count,AudioBufferList *data) {
    (void)context;(void)flags;(void)stamp;(void)bus;
    if(pthread_equal(pthread_self(),main_thread))__atomic_add_fetch(&wrong_thread,1,__ATOMIC_SEQ_CST);
    unsigned long start=__atomic_fetch_add(&frames,count,__ATOMIC_SEQ_CST);float *out=data->mBuffers[0].mData;
    for(UInt32 i=0;i<count;i++)out[2*i]=out[2*i+1]=.2f*sinf(2*3.14159265358979323846*997*(start+i)/32000);
    __atomic_add_fetch(&callbacks,1,__ATOMIC_SEQ_CST);return 0;
}
static void status(const char *phase) {
    printf("{\"phase\":\"%s\",\"callbacks\":%u,\"wrong_thread\":%u}\n",phase,__atomic_load_n(&callbacks,__ATOMIC_SEQ_CST),__atomic_load_n(&wrong_thread,__ATOMIC_SEQ_CST));fflush(stdout);
}
int main(void) {
    main_thread=pthread_self();AudioComponentDescription description={kAudioUnitType_Output,kAudioUnitSubType_HALOutput,kAudioUnitManufacturer_Apple,0,0};
    AudioComponent component=AudioComponentFindNext(NULL,&description);CHECK(component);AudioUnit unit=NULL;CHECK(!AudioComponentInstanceNew(component,&unit));
    AudioStreamBasicDescription format={32000,kAudioFormatLinearPCM,kAudioFormatFlagIsFloat|kAudioFormatFlagIsPacked,8,1,8,2,32,0};
    CHECK(!AudioUnitSetProperty(unit,kAudioUnitProperty_StreamFormat,kAudioUnitScope_Input,0,&format,sizeof(format)));
    AURenderCallbackStruct callback={render,NULL};CHECK(!AudioUnitSetProperty(unit,kAudioUnitProperty_SetRenderCallback,kAudioUnitScope_Input,0,&callback,sizeof(callback)));
    CHECK(!AudioUnitInitialize(unit));status("starting");CHECK(!AudioOutputUnitStart(unit));status("ready");
    char command[16];
    while(fgets(command,sizeof(command),stdin)) {
        command[strcspn(command,"\r\n")]=0;
        if(!strcmp(command,"sample")){status("sample");continue;}
        CHECK(!strcmp(command,"stop"));uint64_t begin=clock_gettime_nsec_np(CLOCK_UPTIME_RAW);OSStatus stopped=AudioOutputUnitStop(unit);double ms=(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)-begin)/1000000.0;
        CHECK(!stopped);unsigned joined=__atomic_load_n(&callbacks,__ATOMIC_SEQ_CST);struct timespec quiet={0,100000000};CHECK(!nanosleep(&quiet,NULL));
        CHECK(__atomic_load_n(&callbacks,__ATOMIC_SEQ_CST)==joined && !wrong_thread);CHECK(!AudioUnitUninitialize(unit));CHECK(!AudioComponentInstanceDispose(unit));
        printf("{\"phase\":\"complete\",\"stop_ms\":%.6f,\"callbacks_at_join\":%u,\"callbacks_after_quiet\":%u,\"quiet_ms\":100,\"dispose\":0}\n",ms,joined,__atomic_load_n(&callbacks,__ATOMIC_SEQ_CST));fflush(stdout);return 0;
    }
    return 1;
}
