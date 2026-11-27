/* SPDX-License-Identifier: MIT -- shared audio output engine. */
#pragma once
#import <AVFoundation/AVFoundation.h>
BOOL mineAVAudioSettingsSupported(NSDictionary *settings);
@interface MineAVAudioReader : NSObject
- (instancetype)initWithAsset:(AVAsset *)asset tracks:(NSArray *)tracks settings:(NSDictionary *)settings audioMix:(AVAudioMix *)mix error:(NSError **)error;
- (BOOL)setTimeRanges:(NSArray<NSValue *> *)ranges error:(NSError **)error;
- (CMSampleBufferRef)copyNextSampleBuffer;
@property(nonatomic,readonly) NSError *error;
@end
