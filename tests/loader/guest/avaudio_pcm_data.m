/* SPDX-License-Identifier: MIT -- finite actual samples, ownership and C converter interop. */
#import <Foundation/Foundation.h>
#import <AVFAudio/AVFAudio.h>
#include <AudioToolbox/AudioToolbox.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <math.h>
extern id objc_storeWeak(id *,id);
extern id objc_loadWeakRetained(id *);
extern void objc_destroyWeak(id *);
static unsigned checks,failures,formatsDead,buffersDead;
#define CHECK(v,label) do{checks++;if(!(v)){failures++;fprintf(stderr,"FAIL %u %s\n",__LINE__,label);}}while(0)
_Static_assert(sizeof(AudioStreamBasicDescription)==40,"ASBD ABI");
_Static_assert(offsetof(AudioBufferList,mBuffers)==8,"ABL ABI");
_Static_assert(sizeof(AVAudioFrameCount)==4 && sizeof(AVAudioFramePosition)==8 && sizeof(AVAudioCommonFormat)==8,"AVAudio ABI");
@interface TrackedFormat:AVAudioFormat @end
@implementation TrackedFormat
- (void)dealloc{formatsDead++;[super dealloc];}
@end
@interface TrackedBuffer:AVAudioPCMBuffer @end
@implementation TrackedBuffer
- (void)dealloc{buffersDead++;[super dealloc];}
@end
static BOOL alive(id *slot){id o=objc_loadWeakRetained(slot);BOOL y=o!=nil;[o release];return y;}
static void dataCase(AVAudioCommonFormat t,BOOL interleaved,UInt32 channels) {
    TrackedFormat *f=[[TrackedFormat alloc]initWithCommonFormat:t sampleRate:48000 channels:channels interleaved:interleaved];
    CHECK(f!=nil,"construct format");if(!f)return;
    CHECK(f.commonFormat==t && f.channelCount==channels && f.sampleRate==48000 && f.interleaved==interleaved,"format metadata");
    TrackedBuffer *b=[[TrackedBuffer alloc]initWithPCMFormat:f frameCapacity:7];
    CHECK(b!=nil,"allocate owned samples");if(!b){[f release];return;}
    CHECK([b isKindOfClass:[AVAudioBuffer class]],"real base class hierarchy");
    id wf=nil,wb=nil;objc_storeWeak(&wf,f);objc_storeWeak(&wb,b);[f release];
    CHECK(alive(&wf),"buffer retains its exact immutable format");CHECK(b.frameCapacity==7,"capacity in frames per channel");
    b.frameLength=5;CHECK(b.frameLength==5,"commit length");
    CHECK(b.stride==(interleaved?channels:1),"typed pointer frame stride");
    const AudioBufferList *list=b.audioBufferList;AudioBufferList *out=b.mutableAudioBufferList;
    CHECK(list->mNumberBuffers==(interleaved?1:channels),"physical plane count");
    UInt32 sampleBytes=t==AVAudioPCMFormatInt16?2:4;
    UInt32 frameBytes=sampleBytes*(interleaved?channels:1);
    for(UInt32 n=0;n<list->mNumberBuffers;n++){
        CHECK(list->mBuffers[n].mDataByteSize==5*frameBytes,"length ABL byte extent");
        CHECK(out->mBuffers[n].mDataByteSize==7*frameBytes,"mutable ABL capacity byte extent");
        CHECK(out->mBuffers[n].mData==list->mBuffers[n].mData,"two views share real samples");
        CHECK(list->mBuffers[n].mNumberChannels==(interleaved?channels:1),"ABL channels per plane");
    }
    CHECK((b.floatChannelData!=NULL)==(t==AVAudioPCMFormatFloat32),"float getter type discrimination");
    CHECK((b.int16ChannelData!=NULL)==(t==AVAudioPCMFormatInt16),"int16 getter type discrimination");
    CHECK((b.int32ChannelData!=NULL)==(t==AVAudioPCMFormatInt32),"int32 getter type discrimination");
    for(UInt32 c=0;c<channels;c++)for(UInt32 frame=0;frame<5;frame++){
        int value=(int)(c*100+frame*3-20);size_t at=frame*b.stride;
        if(t==AVAudioPCMFormatFloat32)b.floatChannelData[c][at]=value/256.f;
        else if(t==AVAudioPCMFormatInt16)b.int16ChannelData[c][at]=value;
        else b.int32ChannelData[c][at]=value*1000000;
    }
    /* Read independently through CoreAudio's physical memory order, not channelData. */
    for(UInt32 c=0;c<channels;c++)for(UInt32 frame=0;frame<5;frame++){
        int value=(int)(c*100+frame*3-20);AudioBuffer raw=list->mBuffers[interleaved?0:c];
        size_t at=interleaved?frame*channels+c:frame;
        if(t==AVAudioPCMFormatFloat32)CHECK(((float *)raw.mData)[at]==value/256.f,"float samples in physical ABL order");
        else if(t==AVAudioPCMFormatInt16)CHECK(((int16_t *)raw.mData)[at]==value,"int16 samples in physical ABL order");
        else CHECK(((int32_t *)raw.mData)[at]==value*1000000,"int32 samples in physical ABL order");
    }
    AVAudioPCMBuffer *copy=[b copy];CHECK(copy!=nil && copy!=b && copy.frameLength==5,"deep buffer copy");
    CHECK(copy.format==b.format,"copy retains the shared immutable format");
    CHECK(copy.audioBufferList->mBuffers[0].mData!=list->mBuffers[0].mData,"copy has separate sample owner");
    CHECK(!memcmp(copy.audioBufferList->mBuffers[0].mData,list->mBuffers[0].mData,5*frameBytes),"copy preserves valid sample bytes");
    memset(list->mBuffers[0].mData,0,5*frameBytes);
    CHECK(memcmp(copy.audioBufferList->mBuffers[0].mData,list->mBuffers[0].mData,5*frameBytes)!=0,"mutations do not alias the copy");
    BOOL raised=NO;@try{b.frameLength=8;}@catch(NSException *e){raised=YES;CHECK([e.name isEqual:NSInvalidArgumentException],"defined overflow exception");}
    CHECK(raised && b.frameLength==5,"overcapacity length rejected without state change");
    b.frameLength=0;CHECK(!b.frameLength && !b.audioBufferList->mBuffers[0].mDataByteSize,"empty valid range");
    b.frameLength=7;CHECK(b.frameLength==7 && b.audioBufferList->mBuffers[0].mDataByteSize==7*frameBytes,"full capacity valid range");
    [b release];CHECK(!alive(&wb),"buffer actually deallocated");CHECK(alive(&wf),"copy keeps format alive");
    [copy release];CHECK(!alive(&wf),"last buffer owner releases format");objc_destroyWeak(&wf);objc_destroyWeak(&wb);
}
struct Pull { AVAudioPCMBuffer *buffer;UInt32 offset; };
static OSStatus pull(AudioConverterRef c,UInt32 *n,AudioBufferList *list,AudioStreamPacketDescription **d,void *arg){
    (void)c;(void)d;struct Pull *p=arg;UInt32 count=p->buffer.frameLength-p->offset;if(count>*n)count=*n;if(count>2)count=2;
    UInt32 bytes=p->buffer.format.streamDescription->mBytesPerFrame;*n=count;list->mNumberBuffers=1;
    list->mBuffers[0]=(AudioBuffer){2,count*bytes,(char *)p->buffer.audioBufferList->mBuffers[0].mData+p->offset*bytes};p->offset+=count;return 0;
}
static void conversion(void){
    AVAudioFormat *f=[[AVAudioFormat alloc]initWithCommonFormat:AVAudioPCMFormatFloat32 sampleRate:44100 channels:2 interleaved:YES];
    AVAudioFormat *i=[[AVAudioFormat alloc]initWithCommonFormat:AVAudioPCMFormatInt16 sampleRate:44100 channels:2 interleaved:YES];
    AVAudioPCMBuffer *in=[[AVAudioPCMBuffer alloc]initWithPCMFormat:f frameCapacity:3],*out=[[AVAudioPCMBuffer alloc]initWithPCMFormat:i frameCapacity:5];
    in.frameLength=3;float samples[]={-1.f,1.f,-.5f,.5f,0.f,.25f};memcpy(in.mutableAudioBufferList->mBuffers[0].mData,samples,sizeof(samples));
    AudioConverterRef converter=NULL;CHECK(AudioConverterNew(f.streamDescription,i.streamDescription,&converter)==0 && converter,"reuse actual Mine PCM converter");
    struct Pull p={in,0};UInt32 frames=out.frameCapacity;AudioBufferList *dest=out.mutableAudioBufferList;
    CHECK(!AudioConverterFillComplexBuffer(converter,pull,&p,&frames,dest,NULL),"actual callback driven conversion into owned capacity");
    CHECK(frames==3 && dest->mBuffers[0].mDataByteSize==12,"converter returns real short-output bytes");
    out.frameLength=frames;const int16_t expected[]={INT16_MIN,INT16_MAX,-16384,16384,0,8192};
    CHECK(out.frameLength==3 && out.audioBufferList->mBuffers[0].mDataByteSize==12,"explicit length commit after converter");
    CHECK(!memcmp(out.audioBufferList->mBuffers[0].mData,expected,sizeof(expected)),"independent expected clip/scale samples");
    CHECK(out.int16ChannelData[1][out.stride]==16384,"converted second channel via interleaved offset");
    AudioConverterDispose(converter);[in release];[out release];[f release];[i release];
}
int main(void){@autoreleasepool{
    for(unsigned t=AVAudioPCMFormatFloat32;t<=AVAudioPCMFormatInt32;t++)if(t!=AVAudioPCMFormatFloat64)
        for(unsigned inter=0;inter<2;inter++)dataCase(t,inter,2);
    dataCase(AVAudioPCMFormatFloat32,NO,3);conversion();
    CHECK(formatsDead==7 && buffersDead==14,"all tracked formats and original/copy buffers destroyed");
    printf("pcm-data checks=%u failures=%u formats_deallocated=%u buffers_deallocated=%u\n",checks,failures,formatsDead,buffersDead);
}return failures?1:0;}
