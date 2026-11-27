/* SPDX-License-Identifier: MIT */
#pragma once
#import <AVFoundation/AVFoundation.h>
@interface AVCompositionTrackSegment (MineSource)
- (AVAssetTrack *)mineSourceTrack;
@end
@interface MineAVCompositionReader : NSObject
- (instancetype)initWithTracks:(NSArray *)tracks settings:(NSDictionary *)settings audioMix:(AVAudioMix *)mix error:(NSError **)error;
- (BOOL)setTimeRanges:(NSArray<NSValue *> *)ranges error:(NSError **)error;
- (CMSampleBufferRef)copyNextSampleBuffer;
@property(readonly) NSError *error;
@end
