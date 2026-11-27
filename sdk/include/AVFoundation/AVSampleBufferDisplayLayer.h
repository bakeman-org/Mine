/* SPDX-License-Identifier: MIT */
#pragma once
#import <CoreMedia/CoreMedia.h>
#import <Foundation/NSNotification.h>
#import <QuartzCore/CALayer.h>
#include <dispatch/dispatch.h>

typedef NSString *AVLayerVideoGravity;
FOUNDATION_EXPORT AVLayerVideoGravity const AVLayerVideoGravityResize,AVLayerVideoGravityResizeAspect,AVLayerVideoGravityResizeAspectFill;
typedef enum : NSInteger {
    AVQueuedSampleBufferRenderingStatusUnknown,
    AVQueuedSampleBufferRenderingStatusRendering,
    AVQueuedSampleBufferRenderingStatusFailed
} AVQueuedSampleBufferRenderingStatus;

FOUNDATION_EXPORT NSNotificationName const AVSampleBufferDisplayLayerFailedToDecodeNotification;
FOUNDATION_EXPORT NSNotificationName const AVSampleBufferDisplayLayerReadyForDisplayDidChangeNotification;
FOUNDATION_EXPORT NSString *const AVSampleBufferDisplayLayerFailedToDecodeNotificationErrorKey;

@interface AVSampleBufferDisplayLayer : CALayer
@property(nonatomic) CMTimebaseRef controlTimebase;
@property(nonatomic,copy) AVLayerVideoGravity videoGravity;
@property(nonatomic,readonly,getter=isReadyForDisplay) BOOL readyForDisplay;
@property(nonatomic,readonly,getter=isReadyForMoreMediaData) BOOL readyForMoreMediaData;
@property(nonatomic,readonly) AVQueuedSampleBufferRenderingStatus status;
@property(nonatomic,readonly,retain) NSError *error;
@property(nonatomic,readonly) BOOL requiresFlushToResumeDecoding;
@property(nonatomic,readonly) BOOL hasSufficientMediaDataForReliablePlaybackStart;
- (void)enqueueSampleBuffer:(CMSampleBufferRef)sampleBuffer;
- (void)requestMediaDataWhenReadyOnQueue:(dispatch_queue_t)queue usingBlock:(void (^)(void))block;
- (void)stopRequestingMediaData;
- (void)flush;
- (void)flushAndRemoveImage;
@end
