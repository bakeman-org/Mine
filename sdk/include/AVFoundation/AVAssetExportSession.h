/* SPDX-License-Identifier: MIT -- asynchronous asset export. */
#pragma once
#import <AVFoundation/AVAsset.h>
typedef NSInteger AVAssetExportSessionStatus;
enum {
    AVAssetExportSessionStatusUnknown=0, AVAssetExportSessionStatusWaiting,
    AVAssetExportSessionStatusExporting, AVAssetExportSessionStatusCompleted,
    AVAssetExportSessionStatusFailed, AVAssetExportSessionStatusCancelled
};
@class AVAudioMix,AVVideoComposition;
@interface AVAssetExportSession : NSObject
+ (NSArray<NSString *> *)allExportPresets;
+ (NSArray<NSString *> *)exportPresetsCompatibleWithAsset:(AVAsset *)asset;
+ (void)determineCompatibilityOfExportPreset:(NSString *)preset withAsset:(AVAsset *)asset
                            outputFileType:(NSString *)type completionHandler:(void (^)(BOOL compatible))handler;
+ (instancetype)exportSessionWithAsset:(AVAsset *)asset presetName:(NSString *)preset;
- (instancetype)initWithAsset:(AVAsset *)asset presetName:(NSString *)preset;
@property(nonatomic,readonly,retain) AVAsset *asset;
@property(nonatomic,readonly,copy) NSString *presetName;
@property(nonatomic,copy) NSURL *outputURL;
@property(nonatomic,copy) NSString *outputFileType;
@property(nonatomic) CMTimeRange timeRange;
@property(nonatomic) BOOL shouldOptimizeForNetworkUse;
@property(nonatomic,copy) NSArray *metadata;
@property(nonatomic,retain) AVAudioMix *audioMix;
@property(nonatomic,retain) AVVideoComposition *videoComposition;
@property(nonatomic) int64_t fileLengthLimit;
@property(nonatomic,readonly,copy) NSArray<NSString *> *supportedFileTypes;
@property(nonatomic,readonly) AVAssetExportSessionStatus status;
@property(nonatomic,readonly) float progress;
@property(nonatomic,readonly,retain) NSError *error;
@property(nonatomic,readonly) int64_t estimatedOutputFileLength;
- (void)determineCompatibleFileTypesWithCompletionHandler:(void (^)(NSArray<NSString *> *types))handler;
- (void)exportAsynchronouslyWithCompletionHandler:(void (^)(void))handler;
- (void)cancelExport;
@end
