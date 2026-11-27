/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>
@class NSSpeechSynthesizer;
FOUNDATION_EXPORT NSString *const NSVoiceIdentifier, *const NSVoiceName, *const NSVoiceLocaleIdentifier;
@protocol NSSpeechSynthesizerDelegate <NSObject>
@optional
- (void)speechSynthesizer:(NSSpeechSynthesizer *)sender didFinishSpeaking:(BOOL)finished;
@end
@interface NSSpeechSynthesizer : NSObject
+ (NSArray<NSString *> *)availableVoices;
+ (NSString *)defaultVoice;
+ (NSDictionary *)attributesForVoice:(NSString *)voice;
+ (BOOL)isAnyApplicationSpeaking;
- (instancetype)initWithVoice:(NSString *)voice;
@property(readonly,copy) NSString *voice;
- (BOOL)setVoice:(NSString *)voice;
@property(getter=isSpeaking,readonly) BOOL speaking;
@property(weak) id<NSSpeechSynthesizerDelegate> delegate;
@property float rate, volume;
- (BOOL)startSpeakingString:(NSString *)text;
- (BOOL)startSpeakingString:(NSString *)text toURL:(NSURL *)url;
- (void)stopSpeaking;
@end
