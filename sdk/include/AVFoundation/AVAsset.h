/* SPDX-License-Identifier: MIT -- file-backed AVFoundation asset subset. */
#pragma once
#import <Foundation/Foundation.h>
#import <CoreMedia/CoreMedia.h>

typedef enum AVKeyValueStatus : NSInteger AVKeyValueStatus;
enum __attribute__((enum_extensibility(open))) AVKeyValueStatus : NSInteger {
    AVKeyValueStatusUnknown = 0,
    AVKeyValueStatusLoading = 1,
    AVKeyValueStatusLoaded = 2,
    AVKeyValueStatusFailed = 3,
    AVKeyValueStatusCancelled = 4,
};

@protocol AVAsynchronousKeyValueLoading <NSObject>
- (AVKeyValueStatus)statusOfValueForKey:(NSString * _Nonnull)key
                                error:(NSError * _Nullable * _Nullable)outError;
- (void)loadValuesAsynchronouslyForKeys:(NSArray<NSString *> * _Nonnull)keys
                      completionHandler:(void (^ _Nullable)(void))handler;
@end

@class AVAssetTrack, AVMetadataItem;
@interface AVAsset : NSObject <AVAsynchronousKeyValueLoading>
+ (instancetype)assetWithURL:(NSURL *)URL;
- (NSArray<AVAssetTrack *> *)tracksWithMediaType:(NSString *)mediaType;
@property(readonly) NSArray<AVAssetTrack *> *tracks;
@property (nonatomic, readonly, copy) NSArray<AVMetadataItem *> *metadata;
@property (nonatomic, readonly, copy) NSArray<AVMetadataItem *> *commonMetadata;
@property (nonatomic, readonly, copy) NSArray<NSString *> *availableMetadataFormats;
- (NSArray<AVMetadataItem *> *)metadataForFormat:(NSString *)format;
- (AVAssetTrack *)trackWithTrackID:(CMPersistentTrackID)trackID;
@property(readonly) CMTime duration;
@property(readonly) CGSize naturalSize;
@property(nonatomic, readonly, getter=isPlayable) BOOL playable;
@end

@interface AVURLAsset : AVAsset
+ (NSArray<NSString *> *)audiovisualTypes;
+ (instancetype)URLAssetWithURL:(NSURL *)URL options:(NSDictionary *)options;
- (instancetype)initWithURL:(NSURL *)URL options:(NSDictionary *)options;
@property(readonly, retain) NSURL *URL;
@end
