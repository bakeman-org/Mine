/* SPDX-License-Identifier: MIT -- Mine's implemented AVFAudio PCM interfaces. */
#pragma once
#include <CoreAudio/CoreAudioTypes.h>
#ifdef __OBJC__
#import <AVFAudio/AVSpeechSynthesis.h>
#import <Foundation/NSCoder.h>
#import <Foundation/NSDictionary.h>

typedef UInt32 AVAudioChannelCount, AVAudioFrameCount, AVAudioPacketCount;
typedef int64_t AVAudioFramePosition;
typedef NSUInteger AVAudioCommonFormat;
enum { AVAudioOtherFormat=0, AVAudioPCMFormatFloat32=1, AVAudioPCMFormatFloat64=2,
       AVAudioPCMFormatInt16=3, AVAudioPCMFormatInt32=4 };
FOUNDATION_EXPORT NSString *const AVFormatIDKey, *const AVSampleRateKey, *const AVNumberOfChannelsKey;
FOUNDATION_EXPORT NSString *const AVLinearPCMBitDepthKey, *const AVLinearPCMIsBigEndianKey,
    *const AVLinearPCMIsFloatKey, *const AVLinearPCMIsNonInterleaved, *const AVChannelLayoutKey;

@interface AVAudioChannelLayout : NSObject <NSCopying, NSSecureCoding>
- (instancetype)initWithLayoutTag:(AudioChannelLayoutTag)tag;
- (instancetype)initWithLayout:(const AudioChannelLayout *)layout;
@property(nonatomic,readonly) const AudioChannelLayout *layout;
@property(nonatomic,readonly) AudioChannelLayoutTag layoutTag;
@property(nonatomic,readonly) AVAudioChannelCount channelCount;
- (BOOL)isEqual:(id)object;
@end
@interface AVAudioFormat : NSObject <NSCopying, NSSecureCoding>
- (instancetype)initWithStreamDescription:(const AudioStreamBasicDescription *)description;
- (instancetype)initWithStreamDescription:(const AudioStreamBasicDescription *)description
                           channelLayout:(AVAudioChannelLayout *)layout;
- (instancetype)initStandardFormatWithSampleRate:(double)sampleRate channels:(AVAudioChannelCount)channels;
- (instancetype)initStandardFormatWithSampleRate:(double)sampleRate channelLayout:(AVAudioChannelLayout *)layout;
- (instancetype)initWithCommonFormat:(AVAudioCommonFormat)format sampleRate:(double)sampleRate
                            channels:(AVAudioChannelCount)channels interleaved:(BOOL)interleaved;
- (instancetype)initWithCommonFormat:(AVAudioCommonFormat)format sampleRate:(double)sampleRate
                         interleaved:(BOOL)interleaved channelLayout:(AVAudioChannelLayout *)layout;
- (instancetype)initWithSettings:(NSDictionary<NSString *,id> *)settings;
@property(nonatomic,readonly) const AudioStreamBasicDescription *streamDescription;
@property(nonatomic,readonly) AVAudioCommonFormat commonFormat;
@property(nonatomic,readonly) AVAudioChannelCount channelCount;
@property(nonatomic,readonly) double sampleRate;
@property(nonatomic,readonly,getter=isStandard) BOOL standard;
@property(nonatomic,readonly,getter=isInterleaved) BOOL interleaved;
@property(nonatomic,readonly) AVAudioChannelLayout *channelLayout;
@property(nonatomic,readonly) NSDictionary<NSString *,id> *settings;
- (BOOL)isEqual:(id)object;
@end
@interface AVAudioBuffer : NSObject <NSCopying>
@property(nonatomic,readonly) AVAudioFormat *format;
@property(nonatomic,readonly) const AudioBufferList *audioBufferList;
@property(nonatomic,readonly) AudioBufferList *mutableAudioBufferList;
@end
@class AVAudioPCMBuffer;
@interface AVAudioPlayer : NSObject
- (instancetype)initWithContentsOfURL:(NSURL *)url error:(NSError **)outError;
- (instancetype)initWithData:(NSData *)data error:(NSError **)outError;
@property(nonatomic,readonly) NSURL *url;
@property(nonatomic,readonly,getter=isPlaying) BOOL playing;
@property(nonatomic) NSTimeInterval currentTime;
@property(nonatomic,readonly) NSTimeInterval duration;
@property(nonatomic) float volume;
- (BOOL)play;
- (void)pause;
- (void)stop;
- (BOOL)prepareToPlay;
@end
@interface AVAudioFile : NSObject
- (instancetype)initForReading:(NSURL *)url error:(NSError **)outError;
- (instancetype)initForWriting:(NSURL *)url settings:(NSDictionary *)settings error:(NSError **)outError;
@property(nonatomic,readonly) AVAudioFormat *processingFormat;
@property(nonatomic) AVAudioFramePosition framePosition;
@property(nonatomic,readonly) AVAudioFramePosition length;
@property(nonatomic,readonly) NSURL *url;
- (BOOL)readIntoBuffer:(AVAudioPCMBuffer *)b error:(NSError **)e;
- (BOOL)writeFromBuffer:(AVAudioPCMBuffer *)b error:(NSError **)e;
@end

@interface AVAudioPCMBuffer : AVAudioBuffer
- (instancetype)initWithPCMFormat:(AVAudioFormat *)format frameCapacity:(AVAudioFrameCount)capacity;
@property(nonatomic,readonly) AVAudioFrameCount frameCapacity;
@property(nonatomic) AVAudioFrameCount frameLength;
@property(nonatomic,readonly) NSUInteger stride;
@property(nonatomic,readonly) float *const *floatChannelData;
@property(nonatomic,readonly) int16_t *const *int16ChannelData;
@property(nonatomic,readonly) int32_t *const *int32ChannelData;
@end
#endif
