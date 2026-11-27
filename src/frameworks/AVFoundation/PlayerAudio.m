/* SPDX-License-Identifier: MIT -- mixed AVAssetReader PCM rendered by the public HAL output component. */
#import "MineAVPlayer.h"
#import <AudioUnit/AudioUnit.h>
#include <string.h>
@implementation MinePlayerAudio {
    AudioUnit _unit; AVAssetReader *_reader; AVAssetReaderAudioMixOutput *_output;
    CMSampleBufferRef _sample;size_t _offset;
}
- (OSStatus)fill:(AudioBufferList *)buffers {
    if(!buffers || buffers->mNumberBuffers!=1)return -50;
    AudioBuffer *target=&buffers->mBuffers[0];UInt32 used=0;
    while(used<target->mDataByteSize) {
        if(!_sample)_sample=[_output copyNextSampleBuffer];
        if(!_sample) {
            memset((char *)target->mData+used,0,target->mDataByteSize-used);
            return used?0:-1;
        }
        CMBlockBufferRef block=CMSampleBufferGetDataBuffer(_sample);
        size_t length=CMBlockBufferGetDataLength(block);
        if(!length || _offset>=length)return -50;
        size_t count=MIN(length-_offset,target->mDataByteSize-used);
        if(CMBlockBufferCopyDataBytes(block,_offset,count,(char *)target->mData+used))return -50;
        used+=count;_offset+=count;
        if(_offset==length){CFRelease(_sample);_sample=NULL;_offset=0;}
    }
    return 0;
}
static OSStatus renderAudio(void *object,AudioUnitRenderActionFlags *flags,const AudioTimeStamp *time,
                            UInt32 bus,UInt32 frames,AudioBufferList *buffers) {
    @autoreleasepool{return [(MinePlayerAudio *)object fill:buffers];}
}
- (instancetype)initWithItem:(AVPlayerItem *)item time:(CMTime)time rate:(float)rate gain:(float)gain error:(NSError **)error {
    if(!(self=[super init]))return nil;
    NSArray *tracks=[item.asset tracksWithMediaType:AVMediaTypeAudio];double renderRate=round(48000.*rate);
    if(!(renderRate>=8000 && renderRate<=384000))goto failed;
    NSDictionary *settings=@{AVFormatIDKey:@(kAudioFormatLinearPCM),AVLinearPCMIsFloatKey:@YES,AVLinearPCMBitDepthKey:@32,
                             AVSampleRateKey:@48000,AVNumberOfChannelsKey:@2};
    _reader=[[AVAssetReader alloc]initWithAsset:item.asset error:error];
    _output=[[AVAssetReaderAudioMixOutput alloc]initWithAudioTracks:tracks audioSettings:settings];_output.audioMix=item.audioMix;
    if(!_reader || ![_reader canAddOutput:_output])goto failed;
    [_reader addOutput:_output];_reader.timeRange=CMTimeRangeFromTimeToTime(time,item.duration);
    if(![_reader startReading]){if(error)*error=_reader.error;goto failed;}
    AudioComponentDescription desc={kAudioUnitType_Output,kAudioUnitSubType_HALOutput,kAudioUnitManufacturer_Apple,0,0};
    AudioComponent component=AudioComponentFindNext(NULL,&desc);
    AudioStreamBasicDescription asbd={renderRate,kAudioFormatLinearPCM,kAudioFormatFlagIsFloat|kAudioFormatFlagIsPacked,8,1,8,2,32,0};
    AURenderCallbackStruct callback={renderAudio,self};
    if(!component || AudioComponentInstanceNew(component,&_unit) ||
       AudioUnitSetProperty(_unit,kAudioUnitProperty_StreamFormat,kAudioUnitScope_Input,0,&asbd,sizeof(asbd)) ||
       AudioUnitSetProperty(_unit,kAudioUnitProperty_SetRenderCallback,kAudioUnitScope_Input,0,&callback,sizeof(callback)) ||
       AudioUnitInitialize(_unit) || AudioUnitSetParameter(_unit,kHALOutputParam_Volume,kAudioUnitScope_Global,0,gain,0) ||
       AudioOutputUnitStart(_unit))goto failed;
    return self;
failed:
    if(error && !*error)*error=minePlayerError(@"Unable to start the audio reader or output device at the requested playback rate.");
    [self release];return nil;
}
- (void)setGain:(float)gain{if(_unit)AudioUnitSetParameter(_unit,kHALOutputParam_Volume,kAudioUnitScope_Global,0,gain,0);}
- (void)dealloc {
    if(_unit)AudioComponentInstanceDispose(_unit);
    if(_sample)CFRelease(_sample);[_reader cancelReading];[_reader release];[_output release];[super dealloc];
}
@end
