/* SPDX-License-Identifier: MIT */
#pragma once
#import <AVFoundation/AVAssetTrack.h>
#import <CoreGraphics/CoreGraphics.h>
#import <CoreGraphics/CGAffineTransform.h>

@interface AVVideoCompositionLayerInstruction : NSObject <NSCopying, NSMutableCopying>
@property(nonatomic, readonly) CMPersistentTrackID trackID;
- (BOOL)getTransformRampForTime:(CMTime)time startTransform:(CGAffineTransform *)start endTransform:(CGAffineTransform *)end timeRange:(CMTimeRange *)range;
- (BOOL)getOpacityRampForTime:(CMTime)time startOpacity:(float *)start endOpacity:(float *)end timeRange:(CMTimeRange *)range;
- (BOOL)getCropRectangleRampForTime:(CMTime)time startCropRectangle:(CGRect *)start endCropRectangle:(CGRect *)end timeRange:(CMTimeRange *)range;
@end

@interface AVMutableVideoCompositionLayerInstruction : AVVideoCompositionLayerInstruction
+ (instancetype)videoCompositionLayerInstruction;
+ (instancetype)videoCompositionLayerInstructionWithAssetTrack:(AVAssetTrack *)track;
@property(nonatomic) CMPersistentTrackID trackID;
- (void)setTransform:(CGAffineTransform)value atTime:(CMTime)time;
- (void)setTransformRampFromStartTransform:(CGAffineTransform)start toEndTransform:(CGAffineTransform)end timeRange:(CMTimeRange)range;
- (void)setOpacity:(float)value atTime:(CMTime)time;
- (void)setOpacityRampFromStartOpacity:(float)start toEndOpacity:(float)end timeRange:(CMTimeRange)range;
- (void)setCropRectangle:(CGRect)value atTime:(CMTime)time;
- (void)setCropRectangleRampFromStartCropRectangle:(CGRect)start toEndCropRectangle:(CGRect)end timeRange:(CMTimeRange)range;
@end

@protocol AVVideoCompositionInstruction <NSObject>
@property(nonatomic, readonly) CMTimeRange timeRange;
@property(nonatomic, readonly) BOOL enablePostProcessing,containsTweening;
@property(nonatomic, readonly) NSArray<NSNumber *> *requiredSourceTrackIDs;
@property(nonatomic, readonly) CMPersistentTrackID passthroughTrackID;
@end
@interface AVVideoCompositionInstruction : NSObject <AVVideoCompositionInstruction, NSCopying, NSMutableCopying>
@property(nonatomic,readonly) CGColorRef backgroundColor;
@property(nonatomic,readonly,copy) NSArray<AVVideoCompositionLayerInstruction *> *layerInstructions;
@end
@interface AVMutableVideoCompositionInstruction : AVVideoCompositionInstruction
+ (instancetype)videoCompositionInstruction;
@property(nonatomic) CMTimeRange timeRange;
@property(nonatomic) BOOL enablePostProcessing;
@property(nonatomic) CGColorRef backgroundColor;
@property(nonatomic,copy) NSArray<AVVideoCompositionLayerInstruction *> *layerInstructions;
@end

@interface AVVideoComposition : NSObject <NSCopying, NSMutableCopying>
@property(nonatomic,readonly) CGSize renderSize;
@property(nonatomic,readonly) float renderScale;
@property(nonatomic,readonly) CMTime frameDuration;
@property(nonatomic,readonly,copy) NSArray<id<AVVideoCompositionInstruction>> *instructions;
@end
@interface AVMutableVideoComposition : AVVideoComposition
+ (instancetype)videoComposition;
@property(nonatomic) CGSize renderSize;
@property(nonatomic) float renderScale;
@property(nonatomic) CMTime frameDuration;
@property(nonatomic,copy) NSArray<id<AVVideoCompositionInstruction>> *instructions;
@end
FOUNDATION_EXPORT CGRect AVMakeRectWithAspectRatioInsideRect(CGSize aspectRatio,CGRect boundingRect);
