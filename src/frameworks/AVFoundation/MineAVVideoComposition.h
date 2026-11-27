/* SPDX-License-Identifier: MIT */
#pragma once
#import <AVFoundation/AVVideoComposition.h>
#import <AVFoundation/AVAssetReader.h>
@interface AVVideoCompositionLayerInstruction (MineRender)
- (void)mineEvaluateTime:(CMTime)time transform:(CGAffineTransform *)transform opacity:(CGFloat *)opacity crop:(CGRect *)crop;
- (BOOL)mineChangesWithTime;
- (BOOL)mineIsIdentity;
@end
@protocol MineVideoSampleReader <NSObject>
- (BOOL)setTimeRanges:(NSArray<NSValue *> *)ranges error:(NSError **)error;
- (CMSampleBufferRef)copyNextSampleBuffer;
@property(nonatomic,readonly) NSError *error;
@end
@interface MineAVVideoReader : NSObject <MineVideoSampleReader>
- (instancetype)initWithComposition:(AVVideoComposition *)composition tracks:(NSArray<AVAssetTrack *> *)tracks nv12:(BOOL)nv12 error:(NSError **)error;
@end
@interface MineAVSurfaceReader : NSObject <MineVideoSampleReader>
- (instancetype)initWithTrack:(AVAssetTrack *)track settings:(NSDictionary *)settings error:(NSError **)error;
@end
