/* SPDX-License-Identifier: MIT */
#pragma once
#import <AVFoundation/AVAssetTrack.h>
#import <CoreGraphics/CoreGraphics.h>
@class AVComposition,AVMutableComposition,AVCompositionTrack,AVMutableCompositionTrack;
@interface AVCompositionTrackSegment : NSObject <NSCopying>
+ (instancetype)compositionTrackSegmentWithURL:(NSURL *)URL trackID:(CMPersistentTrackID)trackID sourceTimeRange:(CMTimeRange)sourceTimeRange targetTimeRange:(CMTimeRange)targetTimeRange;
+ (instancetype)compositionTrackSegmentWithTimeRange:(CMTimeRange)timeRange;
- (instancetype)initWithURL:(NSURL *)URL trackID:(CMPersistentTrackID)trackID sourceTimeRange:(CMTimeRange)sourceTimeRange targetTimeRange:(CMTimeRange)targetTimeRange;
- (instancetype)initWithTimeRange:(CMTimeRange)timeRange;
@property(readonly) NSURL *sourceURL;
@property(readonly) CMPersistentTrackID sourceTrackID;
@property(readonly) CMTimeMapping timeMapping;
@property(readonly,getter=isEmpty) BOOL empty;
@end
@interface AVCompositionTrack : AVAssetTrack <NSCopying,NSMutableCopying>
@property(readonly) NSArray<AVCompositionTrackSegment *> *segments;
- (AVCompositionTrackSegment *)segmentForTrackTime:(CMTime)trackTime;
@property(readonly) CGAffineTransform preferredTransform;
@property(readonly) float preferredVolume;
@property(readonly,getter=isEnabled) BOOL enabled;
@property(readonly) CMTimeScale naturalTimeScale;
@end
@interface AVMutableCompositionTrack : AVCompositionTrack
@property(copy) NSArray<AVCompositionTrackSegment *> *segments;
@property CGAffineTransform preferredTransform;
@property float preferredVolume;
@property(getter=isEnabled) BOOL enabled;
@property CMTimeScale naturalTimeScale;
- (BOOL)insertTimeRange:(CMTimeRange)timeRange ofTrack:(AVAssetTrack *)track atTime:(CMTime)startTime error:(NSError **)error;
- (BOOL)insertTimeRanges:(NSArray<NSValue *> *)timeRanges ofTracks:(NSArray<AVAssetTrack *> *)tracks atTime:(CMTime)startTime error:(NSError **)error;
- (void)insertEmptyTimeRange:(CMTimeRange)timeRange;
- (void)removeTimeRange:(CMTimeRange)timeRange;
- (void)scaleTimeRange:(CMTimeRange)timeRange toDuration:(CMTime)duration;
- (BOOL)validateTrackSegments:(NSArray<AVCompositionTrackSegment *> *)segments error:(NSError **)error;
@end

@interface AVComposition : AVAsset <NSCopying,NSMutableCopying>
@property(readonly) NSArray<AVCompositionTrack *> *tracks;
- (AVCompositionTrack *)trackWithTrackID:(CMPersistentTrackID)trackID;
@end
@interface AVMutableComposition : AVComposition
+ (instancetype)composition;
- (AVMutableCompositionTrack *)addMutableTrackWithMediaType:(NSString *)mediaType preferredTrackID:(CMPersistentTrackID)trackID;
- (void)removeTrack:(AVCompositionTrack *)track;
- (BOOL)insertTimeRange:(CMTimeRange)timeRange ofAsset:(AVAsset *)asset atTime:(CMTime)startTime error:(NSError **)error;
- (void)insertEmptyTimeRange:(CMTimeRange)timeRange;
- (void)removeTimeRange:(CMTimeRange)timeRange;
- (void)scaleTimeRange:(CMTimeRange)timeRange toDuration:(CMTime)duration;
@end
