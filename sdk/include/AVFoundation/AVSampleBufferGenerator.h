/* SPDX-License-Identifier: MIT */
#pragma once
#import <AVFoundation/AVAsset.h>
#import <AVFoundation/AVSampleCursor.h>

typedef enum AVSampleBufferRequestDirection : NSInteger {
    AVSampleBufferRequestDirectionReverse=-1,
    AVSampleBufferRequestDirectionNone=0,
    AVSampleBufferRequestDirectionForward=1,
} AVSampleBufferRequestDirection;
typedef enum AVSampleBufferRequestMode : NSInteger {
    AVSampleBufferRequestModeImmediate=0,
    AVSampleBufferRequestModeScheduled=1,
    AVSampleBufferRequestModeOpportunistic=2,
} AVSampleBufferRequestMode;

@interface AVSampleBufferRequest : NSObject
- (instancetype)initWithStartCursor:(AVSampleCursor *)cursor;
@property(nonatomic, readonly, copy) AVSampleCursor *startCursor;
@property(nonatomic, retain) AVSampleCursor *limitCursor;
@property(nonatomic) AVSampleBufferRequestDirection direction;
@property(nonatomic) NSInteger preferredMinSampleCount;
@property(nonatomic) NSInteger maxSampleCount;
@property(nonatomic) AVSampleBufferRequestMode mode;
@property(nonatomic) CMTime overrideTime;
@end

@interface AVSampleBufferGeneratorBatch : NSObject
- (void)makeDataReadyWithCompletionHandler:(void (^)(NSError *))handler;
- (void)cancel;
@end

@interface AVSampleBufferGenerator : NSObject
- (instancetype)initWithAsset:(AVAsset *)asset timebase:(CMTimebaseRef)timebase;
- (CMSampleBufferRef)createSampleBufferForRequest:(AVSampleBufferRequest *)request __attribute__((cf_returns_retained));
- (CMSampleBufferRef)createSampleBufferForRequest:(AVSampleBufferRequest *)request error:(NSError **)error __attribute__((cf_returns_retained));
- (CMSampleBufferRef)createSampleBufferForRequest:(AVSampleBufferRequest *)request
                                  addingToBatch:(AVSampleBufferGeneratorBatch *)batch error:(NSError **)error __attribute__((cf_returns_retained));
- (AVSampleBufferGeneratorBatch *)makeBatch;
+ (void)notifyOfDataReadyForSampleBuffer:(CMSampleBufferRef)sample completionHandler:(void (^)(BOOL,NSError *))handler;
@end
