/* SPDX-License-Identifier: MIT */
#pragma once
#import <AVFoundation/AVAsset.h>
#import <AVFoundation/AVAudioMix.h>
#import <AVFoundation/AVVideoComposition.h>
#import <Foundation/NSNotification.h>
#include <dispatch/dispatch.h>

typedef NSInteger AVPlayerItemStatus;
enum {AVPlayerItemStatusUnknown,AVPlayerItemStatusReadyToPlay,AVPlayerItemStatusFailed};
typedef NSInteger AVPlayerStatus;
enum {AVPlayerStatusUnknown,AVPlayerStatusReadyToPlay,AVPlayerStatusFailed};
typedef NSInteger AVPlayerTimeControlStatus;
enum {AVPlayerTimeControlStatusPaused,AVPlayerTimeControlStatusWaitingToPlayAtSpecifiedRate,AVPlayerTimeControlStatusPlaying};
@class AVPlayerItemOutput;
FOUNDATION_EXPORT NSNotificationName const AVPlayerItemDidPlayToEndTimeNotification,AVPlayerItemTimeJumpedNotification;
@interface AVPlayerItem : NSObject
+ (instancetype)playerItemWithAsset:(AVAsset *)asset;
+ (instancetype)playerItemWithURL:(NSURL *)url;
- (instancetype)initWithAsset:(AVAsset *)asset;
- (instancetype)initWithURL:(NSURL *)url;
@property(nonatomic,readonly) AVAsset *asset;
@property(nonatomic,readonly) CMTime duration;
@property(nonatomic,readonly) AVPlayerItemStatus status;
@property(nonatomic,readonly) NSError *error;
@property(nonatomic,copy) AVAudioMix *audioMix;
@property(nonatomic,copy) AVVideoComposition *videoComposition;
@property(nonatomic,readonly,copy) NSArray<AVPlayerItemOutput *> *outputs;
- (CMTime)currentTime;
- (void)seekToTime:(CMTime)time;
- (void)seekToTime:(CMTime)time completionHandler:(void (^)(BOOL finished))handler;
- (void)seekToTime:(CMTime)time toleranceBefore:(CMTime)before toleranceAfter:(CMTime)after;
- (void)seekToTime:(CMTime)time toleranceBefore:(CMTime)before toleranceAfter:(CMTime)after completionHandler:(void (^)(BOOL finished))handler;
- (void)addOutput:(AVPlayerItemOutput *)output;
- (void)removeOutput:(AVPlayerItemOutput *)output;
@end

@interface AVPlayer : NSObject
+ (instancetype)playerWithPlayerItem:(AVPlayerItem *)item;
+ (instancetype)playerWithURL:(NSURL *)url;
- (instancetype)initWithPlayerItem:(AVPlayerItem *)item;
- (instancetype)initWithURL:(NSURL *)url;
@property(nonatomic,readonly) AVPlayerItem *currentItem;
@property(nonatomic,readonly) AVPlayerStatus status;
@property(nonatomic,readonly) AVPlayerTimeControlStatus timeControlStatus;
@property(nonatomic,readonly) NSError *error;
@property(nonatomic) float rate,defaultRate,volume;
@property(nonatomic,getter=isMuted) BOOL muted;
- (void)replaceCurrentItemWithPlayerItem:(AVPlayerItem *)item;
- (void)play;
- (void)playImmediatelyAtRate:(float)rate;
- (void)pause;
- (CMTime)currentTime;
- (void)seekToTime:(CMTime)time;
- (void)seekToTime:(CMTime)time completionHandler:(void (^)(BOOL finished))handler;
- (void)seekToTime:(CMTime)time toleranceBefore:(CMTime)before toleranceAfter:(CMTime)after;
- (void)seekToTime:(CMTime)time toleranceBefore:(CMTime)before toleranceAfter:(CMTime)after completionHandler:(void (^)(BOOL finished))handler;
@end

@interface AVPlayerItemOutput : NSObject
@property(nonatomic) BOOL suppressesPlayerRendering;
- (CMTime)itemTimeForHostTime:(CFTimeInterval)seconds;
- (CMTime)itemTimeForMachAbsoluteTime:(int64_t)hostTime;
- (CMTime)itemTimeForCVTimeStamp:(CVTimeStamp)stamp;
@end
@protocol AVPlayerItemOutputPullDelegate <NSObject>
@optional
- (void)outputMediaDataWillChange:(AVPlayerItemOutput *)sender;
- (void)outputSequenceWasFlushed:(AVPlayerItemOutput *)sender;
@end
@interface AVPlayerItemVideoOutput : AVPlayerItemOutput
- (instancetype)initWithPixelBufferAttributes:(NSDictionary *)attributes;
- (instancetype)initWithOutputSettings:(NSDictionary *)settings;
@property(nonatomic,readonly,weak) id<AVPlayerItemOutputPullDelegate> delegate;
@property(nonatomic,readonly) dispatch_queue_t delegateQueue;
- (void)setDelegate:(id<AVPlayerItemOutputPullDelegate>)delegate queue:(dispatch_queue_t)queue;
- (BOOL)hasNewPixelBufferForItemTime:(CMTime)time;
- (CVPixelBufferRef)copyPixelBufferForItemTime:(CMTime)time itemTimeForDisplay:(CMTime *)displayTime;
- (void)requestNotificationOfMediaDataChangeWithAdvanceInterval:(NSTimeInterval)interval;
@end
