/* SPDX-License-Identifier: MIT -- track volume automation. */
#pragma once
#import <AVFoundation/AVAssetTrack.h>
@class AVAudioMixInputParameters;
@interface AVAudioMix : NSObject <NSCopying>
@property(nonatomic,readonly,copy) NSArray<AVAudioMixInputParameters *> *inputParameters;
@end
@interface AVMutableAudioMix : AVAudioMix
+ (instancetype)audioMix;
@property(nonatomic,copy) NSArray<AVAudioMixInputParameters *> *inputParameters;
@end
@interface AVAudioMixInputParameters : NSObject <NSCopying>
@property(nonatomic,readonly) int32_t trackID;
@property(nonatomic,readonly,copy) NSString *audioTimePitchAlgorithm;
- (BOOL)getVolumeRampForTime:(CMTime)time startVolume:(float *)start endVolume:(float *)end timeRange:(CMTimeRange *)range;
@end
@interface AVMutableAudioMixInputParameters : AVAudioMixInputParameters
+ (instancetype)audioMixInputParameters;
+ (instancetype)audioMixInputParametersWithTrack:(AVAssetTrack *)track;
@property(nonatomic) int32_t trackID;
@property(nonatomic,copy) NSString *audioTimePitchAlgorithm;
- (void)setVolume:(float)volume atTime:(CMTime)time;
- (void)setVolumeRampFromStartVolume:(float)start toEndVolume:(float)end timeRange:(CMTimeRange)range;
@end
