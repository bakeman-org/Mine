/* SPDX-License-Identifier: MIT */
#pragma once
#import <AVFoundation/AVAssetTrack.h>

typedef NSInteger AVAssetReaderStatus;
enum {
    AVAssetReaderStatusUnknown,
    AVAssetReaderStatusReading,
    AVAssetReaderStatusCompleted,
    AVAssetReaderStatusFailed,
    AVAssetReaderStatusCancelled,
};

@class AVAssetReaderOutput;
@interface AVAssetReader : NSObject
+ (instancetype)assetReaderWithAsset:(AVAsset *)asset error:(NSError **)error;
- (instancetype)initWithAsset:(AVAsset *)asset error:(NSError **)error;
@property (nonatomic, readonly, strong) AVAsset *asset;
@property (nonatomic, readonly, copy) NSArray<AVAssetReaderOutput *> *outputs;
@property (nonatomic, readonly) AVAssetReaderStatus status;
@property (nonatomic, readonly, strong) NSError *error;
@property (nonatomic) CMTimeRange timeRange;
- (BOOL)canAddOutput:(AVAssetReaderOutput *)output;
- (void)addOutput:(AVAssetReaderOutput *)output;
- (BOOL)startReading;
- (void)cancelReading;
@end

@interface AVAssetReaderOutput : NSObject
@property (nonatomic) BOOL alwaysCopiesSampleData;
@property (nonatomic) BOOL supportsRandomAccess;
@property (nonatomic, copy) NSString *audioTimePitchAlgorithm;
@property (nonatomic, readonly, copy) NSString *mediaType;
- (CMSampleBufferRef)copyNextSampleBuffer;
- (void)resetForReadingTimeRanges:(NSArray<NSValue *> *)timeRanges;
- (void)markConfigurationAsFinal;
@end

@interface AVAssetReaderTrackOutput : AVAssetReaderOutput
+ (instancetype)assetReaderTrackOutputWithTrack:(AVAssetTrack *)track
                                 outputSettings:(NSDictionary *)outputSettings;
- (instancetype)initWithTrack:(AVAssetTrack *)track outputSettings:(NSDictionary *)outputSettings;
@property (nonatomic, readonly, strong) AVAssetTrack *track;
@property (nonatomic, readonly, copy) NSDictionary *outputSettings;
@end

@interface AVAssetReaderSampleReferenceOutput : AVAssetReaderOutput
+ (instancetype)assetReaderSampleReferenceOutputWithTrack:(AVAssetTrack *)track;
- (instancetype)initWithTrack:(AVAssetTrack *)track;
@property (nonatomic, readonly, strong) AVAssetTrack *track;
@end

@class AVCaption, AVCaptionGroup;
@class AVAssetReaderOutputCaptionAdaptor;
@protocol AVAssetReaderCaptionValidationHandling <NSObject>
@optional
- (void)captionAdaptor:(AVAssetReaderOutputCaptionAdaptor *)adaptor didVendCaption:(AVCaption *)caption
    skippingUnsupportedSourceSyntaxElements:(NSArray<NSString *> *)elements;
@end
@interface AVAssetReaderOutputCaptionAdaptor : NSObject
+ (instancetype)assetReaderOutputCaptionAdaptorWithAssetReaderTrackOutput:(AVAssetReaderTrackOutput *)output;
- (instancetype)initWithAssetReaderTrackOutput:(AVAssetReaderTrackOutput *)output;
@property(nonatomic,readonly,retain) AVAssetReaderTrackOutput *assetReaderTrackOutput;
@property(nonatomic,weak) id<AVAssetReaderCaptionValidationHandling> validationDelegate;
- (AVCaptionGroup *)nextCaptionGroup;
- (NSArray<AVCaption *> *)captionsNotPresentInPreviousGroupsInCaptionGroup:(AVCaptionGroup *)captionGroup;
@end

@class AVVideoComposition;
@interface AVAssetReaderVideoCompositionOutput : AVAssetReaderOutput
+ (instancetype)assetReaderVideoCompositionOutputWithVideoTracks:(NSArray<AVAssetTrack *> *)tracks
                                                  videoSettings:(NSDictionary *)settings;
- (instancetype)initWithVideoTracks:(NSArray<AVAssetTrack *> *)tracks videoSettings:(NSDictionary *)settings;
@property(nonatomic,readonly,copy) NSArray<AVAssetTrack *> *videoTracks;
@property(nonatomic,readonly,copy) NSDictionary *videoSettings;
@property(nonatomic,retain) AVVideoComposition *videoComposition;
@end
@class AVAudioMix;
@interface AVAssetReaderAudioMixOutput : AVAssetReaderOutput
+ (instancetype)assetReaderAudioMixOutputWithAudioTracks:(NSArray<AVAssetTrack *> *)tracks audioSettings:(NSDictionary *)settings;
- (instancetype)initWithAudioTracks:(NSArray<AVAssetTrack *> *)tracks audioSettings:(NSDictionary *)settings;
@property(nonatomic,readonly,copy) NSArray<AVAssetTrack *> *audioTracks;
@property(nonatomic,readonly,copy) NSDictionary *audioSettings;
@property(nonatomic,copy) AVAudioMix *audioMix;
@end
