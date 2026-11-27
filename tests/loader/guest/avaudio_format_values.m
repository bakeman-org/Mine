/* SPDX-License-Identifier: MIT -- actual value/coding/error boundaries. */
#import <Foundation/Foundation.h>
#import <AVFAudio/AVFAudio.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
static unsigned checks,failures;
#define CHECK(v,l) do{checks++;if(!(v)){failures++;fprintf(stderr,"FAIL %u %s\n",__LINE__,l);}}while(0)
int main(void){@autoreleasepool{
    AVAudioFormat *f=[[AVAudioFormat alloc]initStandardFormatWithSampleRate:48000 channels:2];
    CHECK(f && f.isStandard && !f.interleaved && f.commonFormat==AVAudioPCMFormatFloat32,"standard deinterleaved float32");
    AudioStreamBasicDescription asbd=*f.streamDescription;AVAudioFormat *snapshot=[[AVAudioFormat alloc]initWithStreamDescription:&asbd];
    asbd.mSampleRate=22050;CHECK(snapshot.sampleRate==48000,"ASBD is copied rather than borrowed");
    CHECK([snapshot isEqual:f] && snapshot.hash==f.hash,"equal immutable values hash consistently");
    AVAudioFormat *copy=[f copy];CHECK(copy==f,"immutable format copy retains identity");[copy release];
    AVAudioFormat *round=[[AVAudioFormat alloc]initWithSettings:f.settings];CHECK([round isEqual:f],"actual settings roundtrip");[round release];
    AudioChannelLayout raw={.mChannelLayoutTag=kAudioChannelLayoutTag_Stereo};
    AVAudioChannelLayout *layout=[[AVAudioChannelLayout alloc]initWithLayout:&raw];raw.mChannelLayoutTag=kAudioChannelLayoutTag_Mono;
    CHECK(layout.channelCount==2 && layout.layoutTag==kAudioChannelLayoutTag_Stereo,"channel layout owns immutable copied layout");
    AVAudioFormat *withLayout=[[AVAudioFormat alloc]initWithStreamDescription:f.streamDescription channelLayout:layout];
    CHECK([withLayout isEqual:f] && withLayout.hash==f.hash,"standard stereo layout equals implicit layout");
    NSError *error=nil;NSData *archive=[NSKeyedArchiver archivedDataWithRootObject:withLayout requiringSecureCoding:YES error:&error];
    CHECK(archive!=nil && !error,"real secure keyed format encode");
    AVAudioFormat *decoded=[NSKeyedUnarchiver unarchivedObjectOfClass:[AVAudioFormat class]fromData:archive error:&error];
    CHECK(decoded && !error && [decoded isEqual:withLayout],"real secure keyed format decode");
    NSData *la=[NSKeyedArchiver archivedDataWithRootObject:layout requiringSecureCoding:YES error:&error];
    AVAudioChannelLayout *ld=[NSKeyedUnarchiver unarchivedObjectOfClass:[AVAudioChannelLayout class]fromData:la error:&error];
    CHECK(ld && [ld isEqual:layout] && ld.hash==layout.hash,"layout real secure coding roundtrip");
    AVAudioFormat *mono1=[[AVAudioFormat alloc]initWithCommonFormat:AVAudioPCMFormatInt16 sampleRate:48000 channels:1 interleaved:YES];
    AVAudioFormat *mono2=[[AVAudioFormat alloc]initWithCommonFormat:AVAudioPCMFormatInt16 sampleRate:48000 channels:1 interleaved:NO];
    CHECK([mono1 isEqual:mono2] && mono1.hash==mono2.hash,"mono PCM interleaveness is semantically irrelevant");
    asbd=*mono1.streamDescription;asbd.mFormatFlags&=~kAudioFormatFlagIsPacked;asbd.mFormatFlags|=kAudioFormatFlagIsAlignedHigh;asbd.mReserved=123;
    AVAudioFormat *equivalent=[[AVAudioFormat alloc]initWithStreamDescription:&asbd];
    CHECK([equivalent isEqual:mono1] && equivalent.hash==mono1.hash,"non-significant packed/alignment/reserved differences ignored");
    CHECK(equivalent.streamDescription->mReserved==0,"reserved field canonicalized");
    CHECK([[AVAudioFormat alloc]initWithCommonFormat:AVAudioPCMFormatFloat32 sampleRate:NAN channels:2 interleaved:NO]==nil,"NaN rate rejected");
    CHECK([[AVAudioFormat alloc]initWithCommonFormat:AVAudioPCMFormatFloat32 sampleRate:0 channels:2 interleaved:NO]==nil,"zero rate rejected");
    CHECK([[AVAudioFormat alloc]initWithCommonFormat:AVAudioPCMFormatFloat32 sampleRate:48000 channels:0 interleaved:NO]==nil,"zero channels rejected");
    CHECK([[AVAudioFormat alloc]initWithCommonFormat:AVAudioOtherFormat sampleRate:48000 channels:2 interleaved:NO]==nil,"unsupported common format not fake accepted");
    asbd=*f.streamDescription;asbd.mBytesPerFrame=3;
    CHECK([[AVAudioFormat alloc]initWithStreamDescription:&asbd]==nil,"inconsistent PCM bytes rejected");
    asbd=*f.streamDescription;asbd.mFormatID='aac ';
    CHECK([[AVAudioFormat alloc]initWithStreamDescription:&asbd]==nil,"unsupported compressed format rejected");
    asbd=*f.streamDescription;asbd.mChannelsPerFrame=3;asbd.mBytesPerFrame=asbd.mBytesPerPacket=4;
    CHECK([[AVAudioFormat alloc]initWithStreamDescription:&asbd]==nil,"ASBD greater than stereo needs explicit layout");
    size_t bytes=offsetof(AudioChannelLayout,mChannelDescriptions)+3*sizeof(AudioChannelDescription);
    NSMutableData *data=[NSMutableData dataWithLength:bytes];AudioChannelLayout *three=data.mutableBytes;three->mNumberChannelDescriptions=3;
    three->mChannelDescriptions[0].mChannelLabel=1;three->mChannelDescriptions[1].mChannelLabel=2;three->mChannelDescriptions[2].mChannelLabel=3;
    AVAudioChannelLayout *l3=[[AVAudioChannelLayout alloc]initWithLayout:three];AVAudioFormat *f3=[[AVAudioFormat alloc]initWithStreamDescription:&asbd channelLayout:l3];
    CHECK(f3 && f3.channelCount==3 && f3.channelLayout.channelCount==3,"actual three channel explicit layout");
    CHECK([[AVAudioFormat alloc]initWithStreamDescription:&asbd channelLayout:layout]==nil,"mismatching layout rejects");
    AVAudioFormat *from3=[[AVAudioFormat alloc]initWithSettings:f3.settings];CHECK([from3 isEqual:f3],"description layout settings bytes roundtrip");
    CHECK(([[AVAudioFormat alloc]initWithSettings:@{AVFormatIDKey:@(kAudioFormatLinearPCM),AVSampleRateKey:@"bad",AVNumberOfChannelsKey:@2}]==nil),"wrong settings type rejected");
    NSMutableDictionary *invalid=[NSMutableDictionary dictionaryWithDictionary:mono1.settings];
    invalid[AVLinearPCMBitDepthKey]=@(4294967312ULL);
    CHECK([[AVAudioFormat alloc]initWithSettings:invalid]==nil,"wide bit depth cannot truncate into Int16");
    invalid=[NSMutableDictionary dictionaryWithDictionary:mono1.settings];invalid[AVFormatIDKey]=@((uint64_t)kAudioFormatLinearPCM+(1ULL<<32));
    CHECK([[AVAudioFormat alloc]initWithSettings:invalid]==nil,"wide formatID cannot truncate into LPCM");
    invalid=[NSMutableDictionary dictionaryWithDictionary:mono1.settings];invalid[AVNumberOfChannelsKey]=@2.5;
    CHECK([[AVAudioFormat alloc]initWithSettings:invalid]==nil,"fractional channel count is not truncated");
    CHECK([[AVAudioPCMBuffer alloc]initWithPCMFormat:nil frameCapacity:7]==nil,"nil PCM format rejected");
    CHECK([[AVAudioPCMBuffer alloc]initWithPCMFormat:f frameCapacity:UINT32_MAX]==nil,"UInt32 per-plane byte overflow rejects before allocation");
    AVAudioPCMBuffer *zero=[[AVAudioPCMBuffer alloc]initWithPCMFormat:f frameCapacity:0];
    CHECK(zero && !zero.frameCapacity,"zero capacity is representable");zero.frameLength=0;CHECK(!zero.audioBufferList->mBuffers[0].mDataByteSize,"zero capacity has empty real ABL");
    [zero release];[from3 release];[f3 release];[l3 release];[equivalent release];[mono1 release];[mono2 release];[withLayout release];[layout release];[snapshot release];[f release];
    printf("format-values checks=%u failures=%u\n",checks,failures);
}return failures?1:0;}
