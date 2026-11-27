/* SPDX-License-Identifier: MIT -- native decode/resample, timeline mixing and owned PCM samples. */
#import "MineAVAudioReaderInternal.h"
#import "MineAVCompositionInternal.h"
#import <AudioToolbox/AudioToolbox.h>
#include <mine/asset_reader_abi.h>
#include <fcntl.h>
#include <limits.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
@interface AVAssetTrack (MineAudioStream)
- (int32_t)mineStreamIndex;
@end
static NSError *audioError(int code) {
    return [NSError errorWithDomain:AVFoundationErrorDomain code:code==MINE_READER_UNSUPPORTED?-11838:-11800
        userInfo:@{NSLocalizedDescriptionKey:code==MINE_READER_UNSUPPORTED?@"The requested audio format, layout or mix is unavailable.":@"The audio reader could not produce the requested samples."}];
}
static BOOL audioNumber(id value,double *out) { if(![value isKindOfClass:NSNumber.class] || !isfinite([value doubleValue]))return NO;*out=[value doubleValue];return YES; }
BOOL mineAVAudioSettingsSupported(NSDictionary *settings) {
    if(!settings)return YES;if(![settings isKindOfClass:NSDictionary.class])return NO;
    NSArray *known=@[AVFormatIDKey,AVSampleRateKey,AVNumberOfChannelsKey,AVLinearPCMBitDepthKey,AVLinearPCMIsFloatKey,AVLinearPCMIsBigEndianKey,AVLinearPCMIsNonInterleaved,AVChannelLayoutKey];
    for(id key in settings) {
        if(![known containsObject:key])return NO;
        if([key isEqual:AVChannelLayoutKey]){if(![settings[key]isKindOfClass:NSData.class])return NO;continue;}
        double value;if(!audioNumber(settings[key],&value))return NO;
        if([key isEqual:AVFormatIDKey] && value!=kAudioFormatLinearPCM)return NO;
        if([key isEqual:AVSampleRateKey] && (value<1 || value>768000 || floor(value)!=value))return NO;
        if([key isEqual:AVNumberOfChannelsKey] && (value<1 || value>32 || floor(value)!=value))return NO;
    }
    BOOL floating=[settings[AVLinearPCMIsFloatKey]boolValue];
    unsigned bits=settings[AVLinearPCMBitDepthKey]?[settings[AVLinearPCMBitDepthKey]unsignedIntValue]:floating?32:16;
    if(floating?(bits!=32 && bits!=64):(bits!=8 && bits!=16 && bits!=24 && bits!=32))return NO;
    return YES;
}
typedef struct { double first,last,start,end;BOOL valid; } AudioGain;
@interface MineAudioLease : NSObject {
@public void *native;mine_reader_audio_frame frame;BOOL ended;AVAudioMixInputParameters *parameters;AudioGain gain;
    NSArray *clips;NSUInteger nextClip;int64_t boundary,offset;float volume;
}
@end
@implementation MineAudioLease
- (void)dealloc { mine_host_asset_reader_audio_close(native);[parameters release];[clips release];[super dealloc]; }
@end
static float gainAt(MineAudioLease *lease,int64_t sample,uint32_t rate) {
    if(!lease->parameters)return 1;
    double time=sample/(double)rate;
    if(!lease->gain.valid || time>=lease->gain.last) {
        float a=1,b=1;CMTimeRange range;
        if(![lease->parameters getVolumeRampForTime:CMTimeMake(sample,rate) startVolume:&a endVolume:&b timeRange:&range])return 1;
        lease->gain=(AudioGain){CMTimeGetSeconds(range.start),CMTimeGetSeconds(CMTimeRangeGetEnd(range)),a,b,YES};
    }
    AudioGain g=lease->gain;
    if(!isfinite(g.last) || g.last<=g.first)return (float)g.start;
    double fraction=fmin(1,fmax(0,(time-g.first)/(g.last-g.first)));return (float)(g.start+(g.end-g.start)*fraction);
}
static BOOL sampleTime(CMTime time,uint32_t rate,int64_t *out) {
    if(!CMTIME_IS_VALID(time) || time.flags&kCMTimeFlags_ImpliedValueFlagsMask || time.epoch || time.value<0 || time.timescale<=0)return NO;
    __int128 n=(__int128)time.value*rate;__int128 result=(n+time.timescale-1)/time.timescale;
    if(result>INT64_MAX)return NO;*out=(int64_t)result;return YES;
}
static int openTrack(AVAssetTrack *track,uint32_t rate,uint32_t channels,void **reader,mine_reader_audio_info *info) {
    if(![track.asset isKindOfClass:AVURLAsset.class])return MINE_READER_UNSUPPORTED;
    NSURL *url=((AVURLAsset *)track.asset).URL;
    if(!url.isFileURL)return MINE_READER_UNSUPPORTED;
    int fd=open(url.fileSystemRepresentation,O_RDONLY|O_CLOEXEC|O_NONBLOCK);
    if(fd<0)return MINE_READER_IO;
    int status=mine_host_asset_reader_audio_open(fd,track.mineStreamIndex,rate,channels,reader,info);
    close(fd);return status;
}
@implementation MineAVAudioReader {
    NSArray *_leases,*_ranges;
    NSUInteger _rangeIndex;
    uint32_t _rate,_channels,_bits;
    uint32_t _nativeLabels[32],_channelMap[32];
    BOOL _floating,_planar,_bigEndian,_timeline;
    CMTime _duration;
    int64_t _position,_end;
    CMAudioFormatDescriptionRef _format;
    NSError *_error;
}
- (instancetype)initWithAsset:(AVAsset *)asset tracks:(NSArray *)tracks settings:(NSDictionary *)settings audioMix:(AVAudioMix *)mix error:(NSError **)error {
    if(error)*error=nil;if(!(self=[super init]))return nil;
    if(!mineAVAudioSettingsSupported(settings) || !tracks.count || (mix && ![mix isKindOfClass:AVAudioMix.class]))goto unsupported;
    _rate=[settings[AVSampleRateKey]unsignedIntValue];_channels=[settings[AVNumberOfChannelsKey]unsignedIntValue];
    _floating=[settings[AVLinearPCMIsFloatKey]boolValue];_planar=[settings[AVLinearPCMIsNonInterleaved]boolValue];_bigEndian=[settings[AVLinearPCMIsBigEndianKey]boolValue];
    _bits=settings[AVLinearPCMBitDepthKey]?[settings[AVLinearPCMBitDepthKey]unsignedIntValue]:_floating?32:16;
    _timeline=[asset isKindOfClass:AVComposition.class];_duration=asset.duration;
    BOOL haveFormat=NO;NSMutableArray *leases=[NSMutableArray array];
    for(AVAssetTrack *track in tracks) {
        if(![track isKindOfClass:AVAssetTrack.class] || track.asset!=asset || ![track.mediaType isEqual:AVMediaTypeAudio])goto unsupported;
        MineAudioLease *lease=[[[MineAudioLease alloc]init]autorelease];lease->volume=1;
        AVAssetTrack *fileTrack=track;
        if(_timeline) {
            if(![track isKindOfClass:AVCompositionTrack.class])goto unsupported;
            AVCompositionTrack *composition=(id)track;lease->volume=composition.enabled?composition.preferredVolume:0;
            NSMutableArray *clips=[NSMutableArray array];
            for(AVCompositionTrackSegment *clip in composition.segments) {
                if(clip.empty)continue;
                if(!clip.mineSourceTrack || CMTimeCompare(clip.timeMapping.source.duration,clip.timeMapping.target.duration))goto unsupported;
                [clips addObject:clip];
            }
            lease->clips=[clips copy];fileTrack=[clips.firstObject mineSourceTrack];
        }
        if(fileTrack && (!_timeline || !haveFormat)) {
            mine_reader_audio_info info={0};
            int status=openTrack(fileTrack,_rate,_channels,&lease->native,&info);
            if(status){if(error)*error=audioError(status);[self release];return nil;}
            _rate=info.sample_rate;_channels=info.channels;haveFormat=YES;
            memcpy(_nativeLabels,info.channel_labels,sizeof(_nativeLabels));
            if(_timeline){mine_host_asset_reader_audio_close(lease->native);lease->native=NULL;}
        }
        for(AVAudioMixInputParameters *p in mix.inputParameters)if(p.trackID==track.trackID){[lease->parameters release];lease->parameters=[p copy];}
        [leases addObject:lease];
    }
    if(!haveFormat) {
        if(!_rate)_rate=48000;if(!_channels)_channels=2;
        if(_channels>2)goto unsupported;
        _nativeLabels[0]=_channels==1?3:1;_nativeLabels[1]=2;
    }
    _leases=[leases copy];
    NSData *layout=settings[AVChannelLayoutKey];AudioChannelLayout standard={0};NSData *expanded=nil;
    if(layout) {
        if(layout.length<offsetof(AudioChannelLayout,mChannelDescriptions))goto unsupported;
        const AudioChannelLayout *value=layout.bytes;
        if(value->mNumberChannelDescriptions>(layout.length - offsetof(AudioChannelLayout,mChannelDescriptions))/sizeof(AudioChannelDescription))goto unsupported;
        if(value->mChannelLayoutTag==kAudioChannelLayoutTag_UseChannelDescriptions) {
            if(value->mNumberChannelDescriptions!=_channels)goto unsupported;
            expanded=layout;
        }else {
            AudioFormatPropertyID property=value->mChannelLayoutTag==kAudioChannelLayoutTag_UseChannelBitmap?kAudioFormatProperty_ChannelLayoutForBitmap:kAudioFormatProperty_ChannelLayoutForTag;
            uint32_t spec=property==kAudioFormatProperty_ChannelLayoutForBitmap?value->mChannelBitmap:value->mChannelLayoutTag,size=0;
            if(AudioFormatGetPropertyInfo(property,sizeof(spec),&spec,&size) || size<offsetof(AudioChannelLayout,mChannelDescriptions))goto unsupported;
            NSMutableData *decoded=[NSMutableData dataWithLength:size];
            if(AudioFormatGetProperty(property,sizeof(spec),&spec,&size,decoded.mutableBytes))goto unsupported;
            expanded=decoded;
        }
    }else {
        NSMutableData *descriptions=[NSMutableData dataWithLength:offsetof(AudioChannelLayout,mChannelDescriptions)+(size_t)_channels*sizeof(AudioChannelDescription)];
        AudioChannelLayout *value=descriptions.mutableBytes;value->mNumberChannelDescriptions=_channels;
        for(uint32_t i=0;i<_channels;++i)value->mChannelDescriptions[i].mChannelLabel=_nativeLabels[i];
        expanded=descriptions;
        if(_channels<=2) {
            standard.mChannelLayoutTag=_channels==1?kAudioChannelLayoutTag_Mono:kAudioChannelLayoutTag_Stereo;
            layout=[NSData dataWithBytes:&standard length:offsetof(AudioChannelLayout,mChannelDescriptions)];
        }else layout=descriptions;
    }
    const AudioChannelLayout *order=expanded.bytes;
    if(order->mNumberChannelDescriptions!=_channels)goto unsupported;
    uint32_t used=0;
    for(uint32_t c=0;c<_channels;++c) {
        const AudioChannelDescription *description=&order->mChannelDescriptions[c];uint32_t label=description->mChannelLabel;
        if(description->mChannelFlags)goto unsupported;
        if(_channels==1 && label==42)label=3;
        uint32_t input=0;while(input<_channels && _nativeLabels[input]!=label)++input;
        if(input==_channels || (used&(1u<<input)))goto unsupported;
        used|=1u<<input;_channelMap[c]=input;
    }
    unsigned bytes=_bits/8;
    AudioStreamBasicDescription format={.mSampleRate=_rate,.mFormatID=kAudioFormatLinearPCM,
        .mFormatFlags=kAudioFormatFlagIsPacked|(_floating?kAudioFormatFlagIsFloat:kAudioFormatFlagIsSignedInteger)|(_planar?kAudioFormatFlagIsNonInterleaved:0)|(_bigEndian?kAudioFormatFlagIsBigEndian:0),
        .mBytesPerPacket=bytes*(_planar?1:_channels),.mFramesPerPacket=1,.mBytesPerFrame=bytes*(_planar?1:_channels),.mChannelsPerFrame=_channels,.mBitsPerChannel=_bits};
    if(CMAudioFormatDescriptionCreate(NULL,&format,layout.length,layout.bytes,0,NULL,NULL,&_format))goto unsupported;
    return self;
unsupported:if(error)*error=audioError(MINE_READER_UNSUPPORTED);[self release];return nil;
}
- (NSError *)error{return _error;}
- (BOOL)mineSetRange:(NSUInteger)index {
    if(index>=_ranges.count)return NO;
    CMTimeRange range=[_ranges[index]CMTimeRangeValue];int64_t begin,end=INT64_MAX;
    if(!sampleTime(range.start,_rate,&begin))return NO;
    if(!(range.duration.flags&kCMTimeFlags_PositiveInfinity) && !sampleTime(CMTimeRangeGetEnd(range),_rate,&end))return NO;
    if(_timeline) {
        int64_t duration;if(!sampleTime(_duration,_rate,&duration))return NO;
        end=MIN(end,duration);if(end<begin)end=begin;
    }
    if(end<begin)return NO;
    for(MineAudioLease *lease in _leases) {
        int status=0;
        if(_timeline) {
            mine_host_asset_reader_audio_close(lease->native);lease->native=NULL;
            lease->nextClip=0;lease->boundary=0;
        }else status=mine_host_asset_reader_audio_range(lease->native,begin,end);
        if(status){[_error release];_error=[audioError(status)retain];return NO;}
        lease->frame=(mine_reader_audio_frame){0};lease->ended=NO;lease->gain.valid=NO;
    }
    _position=begin;_end=end;_rangeIndex=index;return YES;
}
- (BOOL)setTimeRanges:(NSArray<NSValue *> *)ranges error:(NSError **)error {
    if(error)*error=nil;
    for(NSValue *value in ranges) {
        if(![value isKindOfClass:NSValue.class] || strcmp(value.objCType,@encode(CMTimeRange))){if(error)*error=audioError(MINE_READER_INVALID);return NO;}
        CMTimeRange range=value.CMTimeRangeValue;int64_t begin,end;
        if(!sampleTime(range.start,_rate,&begin) || !CMTIME_IS_VALID(range.duration) || range.duration.epoch ||
           (!(range.duration.flags&kCMTimeFlags_PositiveInfinity) && (!sampleTime(CMTimeRangeGetEnd(range),_rate,&end) || end<begin))) {
            if(error)*error=audioError(MINE_READER_INVALID);return NO;
        }
    }
    [_ranges release];_ranges=[ranges copy];[_error release];_error=nil;_rangeIndex=0;
    if(!ranges.count){_position=_end=0;return YES;}
    if(![self mineSetRange:0]){if(error)*error=_error?:audioError(MINE_READER_IO);return NO;}return YES;
}
- (int)mineAdvanceLease:(MineAudioLease *)lease at:(int64_t)position {
    mine_host_asset_reader_audio_close(lease->native);lease->native=NULL;
    lease->frame=(mine_reader_audio_frame){0};
    while(lease->nextClip<lease->clips.count) {
        AVCompositionTrackSegment *clip=lease->clips[lease->nextClip];CMTimeMapping map=clip.timeMapping;
        int64_t begin,end,source,sourceEnd;
        if(!sampleTime(map.target.start,_rate,&begin) || !sampleTime(CMTimeRangeGetEnd(map.target),_rate,&end) ||
           !sampleTime(map.source.start,_rate,&source) || !sampleTime(CMTimeRangeGetEnd(map.source),_rate,&sourceEnd))return MINE_READER_INVALID;
        if(position<begin){lease->boundary=begin;return MINE_READER_OK;}
        ++lease->nextClip;if(position>=end)continue;
        lease->boundary=end;lease->offset=begin-source;
        int64_t from,to;
        if(__builtin_add_overflow(source,position-begin,&from) ||
           __builtin_add_overflow(source,MIN(end,_end)-begin,&to))return MINE_READER_INVALID;
        to=MIN(to,sourceEnd);
        if(from>=to)return MINE_READER_OK;
        mine_reader_audio_info info={0};
        int status=openTrack(clip.mineSourceTrack,_rate,_channels,&lease->native,&info);
        if(status)return status;
        if(info.channels!=_channels || info.sample_rate!=_rate || memcmp(info.channel_labels,_nativeLabels,_channels*sizeof(uint32_t)))return MINE_READER_UNSUPPORTED;
        return mine_host_asset_reader_audio_range(lease->native,from,to);
    }
    lease->ended=YES;return MINE_READER_OK;
}
- (BOOL)minePeek:(MineAudioLease *)lease at:(int64_t)position {
    int status=0;
    if(_timeline && !lease->ended && position>=lease->boundary)status=[self mineAdvanceLease:lease at:position];
    if(!status && !lease->native)return YES;
    while(!status && !lease->ended && (!lease->frame.frames || lease->frame.start+lease->frame.frames<=position)) {
        status=mine_host_asset_reader_audio_next(lease->native,&lease->frame);
        if(status==MINE_READER_END) {
            if(_timeline){mine_host_asset_reader_audio_close(lease->native);lease->native=NULL;}
            else lease->ended=YES;
            lease->frame=(mine_reader_audio_frame){0};return YES;
        }
        if(!status && _timeline && __builtin_add_overflow(lease->frame.start,lease->offset,&lease->frame.start))status=MINE_READER_INVALID;
    }
    if(status){[_error release];_error=[audioError(status)retain];return NO;}return YES;
}
- (CMSampleBufferRef)copyNextSampleBuffer {
    if(_error || !_ranges.count)return NULL;
    for(;;) {
        if(_position>=_end) {if(_rangeIndex+1<_ranges.count && [self mineSetRange:_rangeIndex+1])continue;return NULL;}
        BOOL alive=NO;
        for(MineAudioLease *lease in _leases){if(![self minePeek:lease at:_position])return NULL;if(!lease->ended)alive=YES;}
        if(!alive && !_timeline){if(_rangeIndex+1<_ranges.count && [self mineSetRange:_rangeIndex+1])continue;return NULL;}
        uint32_t frames=(uint32_t)MIN((int64_t)1024,_end-_position);size_t values=(size_t)frames*_channels;
        float *mixed=calloc(values,sizeof(*mixed));if(!mixed){_error=[audioError(MINE_READER_MEMORY)retain];return NULL;}
        int64_t used=_position;
        for(MineAudioLease *lease in _leases)for(uint32_t i=0;i<frames;++i) {
            int64_t time=_position+i;
            if(![self minePeek:lease at:time]){free(mixed);return NULL;}
            if(lease->ended || !lease->frame.frames || lease->frame.start>time)continue;
            size_t source=(size_t)(time-lease->frame.start)*_channels;float gain=lease->volume*gainAt(lease,time,_rate);
            for(uint32_t c=0;c<_channels;++c)mixed[(size_t)i*_channels+c]+=lease->frame.samples[source+_channelMap[c]]*gain;
            used=time+1>used?time+1:used;
        }
        BOOL ended=YES;for(MineAudioLease *lease in _leases)if(!lease->ended){ended=NO;break;}
        if(ended && !_timeline)frames=(uint32_t)(used-_position);
        if(!frames){free(mixed);if(_rangeIndex+1<_ranges.count && [self mineSetRange:_rangeIndex+1])continue;return NULL;}
        unsigned bytes=_bits/8;size_t length=(size_t)frames*_channels*bytes;
        CMBlockBufferRef block=NULL;OSStatus status=CMBlockBufferCreateWithMemoryBlock(NULL,NULL,length,NULL,NULL,0,length,kCMBlockBufferAssureMemoryNowFlag,&block);
        char *storage=NULL;if(!status)status=CMBlockBufferGetDataPointer(block,0,NULL,NULL,&storage);
        if(status || !storage){free(mixed);if(block)CFRelease(block);_error=[audioError(MINE_READER_MEMORY)retain];return NULL;}
        for(uint32_t i=0;i<frames;++i)for(uint32_t c=0;c<_channels;++c) {
            double sample=mixed[(size_t)i*_channels+c];if(!isfinite(sample))sample=0;
            uint64_t bits=0;
            if(_floating) {
                if(_bits==32){float value=(float)sample;uint32_t raw;memcpy(&raw,&value,4);bits=raw;}
                else memcpy(&bits,&sample,8);
            }else {double scale=ldexp(1.,_bits-1);sample=fmax(-1,fmin(1,sample));int64_t value=(int64_t)llround(sample*scale);if(value>=(int64_t)scale)value=(int64_t)scale-1;bits=(uint64_t)value;}
            size_t index=_planar?((size_t)c*frames+i):((size_t)i*_channels+c);
            for(unsigned b=0;b<bytes;++b)storage[index*bytes+(_bigEndian?bytes-1-b:b)]=(unsigned char)(bits>>(b*8));
        }
        free(mixed);CMSampleBufferRef result=NULL;
        CMSampleTimingInfo timing={CMTimeMake(1,_rate),CMTimeMake(_position,_rate),kCMTimeInvalid};size_t sampleSize=bytes*_channels;
        status=CMSampleBufferCreate(NULL,block,1,NULL,NULL,_format,frames,1,&timing,1,&sampleSize,&result);CFRelease(block);
        if(status){_error=[audioError(MINE_READER_MEMORY)retain];return NULL;}
        _position+=frames;return result;
    }
}
- (void)dealloc{[_leases release];[_ranges release];[_error release];if(_format)CFRelease(_format);[super dealloc];}
@end
