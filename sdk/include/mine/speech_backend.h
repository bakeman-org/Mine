/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSSpeechSynthesizer.h>

@interface NSSpeechSynthesizer (MineSpeechBackend)
+ (NSDictionary<NSString *, NSDictionary *> *)mineVoiceAttributes;
- (void)mineSetPitchMultiplier:(float)pitch;
- (BOOL)mineSetSpeechPaused:(BOOL)paused;
@end
