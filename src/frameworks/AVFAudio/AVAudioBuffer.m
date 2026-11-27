/* SPDX-License-Identifier: MIT -- original Mine owned PCM samples and ABL views. */
#import <AVFAudio/AVFAudio.h>
#import <Foundation/NSException.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>

static void invalid(NSString *reason) {
    [[NSException exceptionWithName:NSInvalidArgumentException reason:reason userInfo:nil]raise];
}
@interface AVAudioBuffer ()
- (instancetype)mine_initBuffer;
@end
@implementation AVAudioBuffer
/* This public superclass is abstract; concrete buffers own their sample storage. */
- (instancetype)init{[self release];return nil;}
- (instancetype)mine_initBuffer{return [super init];}
- (AVAudioFormat *)format{return nil;}
- (const AudioBufferList *)audioBufferList{return NULL;}
- (AudioBufferList *)mutableAudioBufferList{return NULL;}
- (id)copyWithZone:(NSZone *)z{(void)z;invalid(@"AVAudioBuffer requires a concrete buffer type");return nil;}
@end

@implementation AVAudioPCMBuffer {
    AVAudioFormat *_format;
    AVAudioFrameCount _capacity;
    UInt32 _bufferCount, _bytesPerFrame;
    AudioBufferList *_lengthList, *_capacityList;
    void **_storage, **_channelPointers;
}
- (instancetype)initWithPCMFormat:(AVAudioFormat *)format frameCapacity:(AVAudioFrameCount)capacity {
    if(!(self=[super mine_initBuffer]))return nil;
    if(![format isKindOfClass:[AVAudioFormat class]] || format.commonFormat==AVAudioOtherFormat){[self release];return nil;}
    const AudioStreamBasicDescription *f=format.streamDescription;
    uint64_t planeBytes=(uint64_t)capacity*f->mBytesPerFrame;
    if(!f->mBytesPerFrame || planeBytes>UINT32_MAX){[self release];return nil;}
    _format=[format retain];_capacity=capacity;_bytesPerFrame=f->mBytesPerFrame;
    _bufferCount=format.interleaved?1:format.channelCount;
    /* UInt32 plane counts fit the LP64 ABL/pointer-table size calculations. */
    size_t headerBytes=offsetof(AudioBufferList,mBuffers)+(size_t)_bufferCount*sizeof(AudioBuffer);
    _lengthList=calloc(1,headerBytes);_capacityList=calloc(1,headerBytes);
    _storage=calloc(_bufferCount,sizeof(void *));_channelPointers=calloc(format.channelCount,sizeof(void *));
    if(!_lengthList||!_capacityList||!_storage||!_channelPointers){[self release];return nil;}
    _lengthList->mNumberBuffers=_capacityList->mNumberBuffers=_bufferCount;
    for(UInt32 i=0;i<_bufferCount;i++){
        /* A zero-capacity buffer still has a stable non-dereferenceable data address. */
        _storage[i]=calloc(1,planeBytes?(size_t)planeBytes:_bytesPerFrame);
        if(!_storage[i]){[self release];return nil;}
        AudioBuffer b={format.interleaved?format.channelCount:1,0,_storage[i]};
        _lengthList->mBuffers[i]=b;b.mDataByteSize=(UInt32)planeBytes;_capacityList->mBuffers[i]=b;
    }
    size_t sampleBytes=f->mBitsPerChannel/8;
    for(UInt32 c=0;c<format.channelCount;c++)_channelPointers[c]=format.interleaved?
        (char *)_storage[0]+(size_t)c*sampleBytes:_storage[c];
    return self;
}
- (void)dealloc {
    if(_storage)for(UInt32 i=0;i<_bufferCount;i++)free(_storage[i]);
    free(_storage);free(_channelPointers);free(_lengthList);free(_capacityList);[_format release];[super dealloc];
}
- (AVAudioFormat *)format{return _format;}
- (AVAudioFrameCount)frameCapacity{return _capacity;}
- (AVAudioFrameCount)frameLength {
    if(_lengthList->mNumberBuffers!=_bufferCount)invalid(@"PCM buffer length view has inconsistent buffer count");
    UInt32 bytes=_lengthList->mBuffers[0].mDataByteSize;
    if(bytes%_bytesPerFrame || bytes/_bytesPerFrame>_capacity)invalid(@"PCM buffer byte length is outside its allocated capacity");
    for(UInt32 i=0;i<_bufferCount;i++){
        AudioBuffer *b=&_lengthList->mBuffers[i];
        if(b->mDataByteSize!=bytes || b->mData!=_storage[i] || b->mNumberChannels!=(_format.interleaved?_format.channelCount:1))
            invalid(@"PCM buffer length view has inconsistent planes");
    }
    return bytes/_bytesPerFrame;
}
- (void)setFrameLength:(AVAudioFrameCount)length {
    if(length>_capacity)invalid(@"PCM frameLength exceeds frameCapacity");
    for(UInt32 i=0;i<_bufferCount;i++)_lengthList->mBuffers[i].mDataByteSize=length*_bytesPerFrame;
}
- (const AudioBufferList *)audioBufferList{(void)self.frameLength;return _lengthList;}
- (AudioBufferList *)mutableAudioBufferList {
    /* CoreAudio output APIs receive writable capacity, not a claim of valid data.
       After filling it the caller explicitly commits a length using frameLength. */
    for(UInt32 i=0;i<_bufferCount;i++){
        _capacityList->mBuffers[i].mNumberChannels=_format.interleaved?_format.channelCount:1;
        _capacityList->mBuffers[i].mDataByteSize=_capacity*_bytesPerFrame;
        _capacityList->mBuffers[i].mData=_storage[i];
    }
    return _capacityList;
}
- (NSUInteger)stride{return _format.interleaved?_format.channelCount:1;}
- (float *const *)floatChannelData{return _format.commonFormat==AVAudioPCMFormatFloat32?(float *const *)_channelPointers:NULL;}
- (int16_t *const *)int16ChannelData{return _format.commonFormat==AVAudioPCMFormatInt16?(int16_t *const *)_channelPointers:NULL;}
- (int32_t *const *)int32ChannelData{return _format.commonFormat==AVAudioPCMFormatInt32?(int32_t *const *)_channelPointers:NULL;}
- (id)copyWithZone:(NSZone *)zone {
    (void)zone;AVAudioFrameCount length=self.frameLength;
    AVAudioPCMBuffer *copy=[[[self class]alloc]initWithPCMFormat:_format frameCapacity:_capacity];
    if(copy){
        [copy setFrameLength:length];
        for(UInt32 i=0;i<_bufferCount;i++)memcpy(copy->_storage[i],_storage[i],_lengthList->mBuffers[i].mDataByteSize);
    }
    return copy;
}
@end
