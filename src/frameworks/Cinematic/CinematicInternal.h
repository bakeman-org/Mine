/* SPDX-License-Identifier: MIT */
#pragma once
#import <Cinematic/Cinematic.h>

static inline BOOL CNFiniteTime(CMTime time) {
    return CMTIME_IS_VALID(time) && time.timescale > 0 &&
           !(time.flags & (kCMTimeFlags_PositiveInfinity | kCMTimeFlags_NegativeInfinity | kCMTimeFlags_Indefinite));
}

@interface CNAssetInfo (MineFileTracks)
+ (CNAssetInfo *)mineInfoWithAsset:(AVAsset *)asset error:(NSError **)error;
@property(readonly) NSInteger mineRenderingVersion;
@property(readonly) float mineRecordedFNumber;
@end

@interface CNDetection (MineIdentifiers)
- (CNDetection *)mineDetectionAtTime:(CMTime)time identifier:(CNDetectionID)identifier
                            groupID:(CNDetectionGroupID)group disparity:(float)disparity;
@end

@interface CNDecision (MineDecisionOrigin)
- (CNDecision *)mineDecisionAtTime:(CMTime)time user:(BOOL)user;
@end

@interface CNDetectionTrack (MineIdentifiers)
- (CNDetectionTrack *)mineTrackWithIdentifier:(CNDetectionID)identifier;
- (NSArray<CNDetection *> *)mineDetections;
- (instancetype)mineInitWithType:(CNDetectionType)type identifier:(CNDetectionID)identifier
                      detections:(NSArray<CNDetection *> *)detections;
- (void)mineSetRecordedGroup:(CNDetectionGroupID)group;
@end


@interface CNScriptChanges (MineSnapshot)
- (instancetype)mineInitWithFNumber:(float)aperture decisions:(NSArray<CNDecision *> *)decisions
                              tracks:(NSArray<CNDetectionTrack *> *)tracks;
@end
