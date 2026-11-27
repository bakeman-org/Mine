/* SPDX-License-Identifier: MIT -- owned image snapshots from timed media. */
#pragma once
#import <AVFoundation/AVAsset.h>
#import <CoreGraphics/CGImage.h>
typedef NSInteger AVAssetImageGeneratorResult;
enum { AVAssetImageGeneratorSucceeded=0,AVAssetImageGeneratorFailed=1,AVAssetImageGeneratorCancelled=2 };
FOUNDATION_EXPORT NSString * const AVAssetImageGeneratorApertureModeEncodedPixels;
FOUNDATION_EXPORT NSString * const AVAssetImageGeneratorApertureModeCleanAperture;
FOUNDATION_EXPORT NSString * const AVAssetImageGeneratorApertureModeProductionAperture;
@class AVVideoComposition;
@interface AVAssetImageGenerator : NSObject
+ (instancetype)assetImageGeneratorWithAsset:(AVAsset *)asset;
- (instancetype)initWithAsset:(AVAsset *)asset;
@property(nonatomic,readonly,retain) AVAsset *asset;
@property(nonatomic) CGSize maximumSize;
@property(nonatomic) BOOL appliesPreferredTrackTransform;
@property(nonatomic) CMTime requestedTimeToleranceBefore,requestedTimeToleranceAfter;
@property(nonatomic,copy) NSString *apertureMode;
@property(nonatomic,retain) AVVideoComposition *videoComposition;
- (CGImageRef)copyCGImageAtTime:(CMTime)time actualTime:(CMTime *)actualTime error:(NSError **)error;
- (void)generateCGImagesAsynchronouslyForTimes:(NSArray<NSValue *> *)times
    completionHandler:(void (^)(CMTime requestedTime,CGImageRef image,CMTime actualTime,AVAssetImageGeneratorResult result,NSError *error))handler;
- (void)cancelAllCGImageGeneration;
@end
