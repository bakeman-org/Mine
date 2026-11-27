/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreGraphics/CoreGraphics.h>

@class AVAsset, AVAssetTrack, AVTimedMetadataGroup, NSProgress;
@class CNScriptChanges;

@interface CNAssetInfo : NSObject
+ (void)loadFromAsset:(AVAsset *)asset
    completionHandler:(void (^)(CNAssetInfo *, NSError *))completionHandler;
@property(readonly, retain) AVAsset *asset;
@property(readonly, retain) AVAssetTrack *cinematicVideoTrack, *cinematicDisparityTrack, *cinematicMetadataTrack;
@property(readonly, retain) AVAssetTrack *frameTimingTrack;
@property(readonly, copy) NSArray<AVAssetTrack *> *allCinematicTracks;
@property(readonly, copy) NSArray<NSNumber *> *sampleDataTrackIDs;
@property(readonly) CMTimeRange timeRange;
@property(readonly) CGSize naturalSize, preferredSize;
@property(readonly) CGAffineTransform preferredTransform;
@end

typedef int64_t CNDetectionID, CNDetectionGroupID;
typedef NSInteger CNDetectionType;
enum {
    CNDetectionTypeUnknown = 0,
    CNDetectionTypeHumanFace = 1, CNDetectionTypeHumanHead = 2, CNDetectionTypeHumanTorso = 3,
    CNDetectionTypeCatBody = 4, CNDetectionTypeDogBody = 5,
    CNDetectionTypeCatHead = 9, CNDetectionTypeDogHead = 10, CNDetectionTypeSportsBall = 11,
    CNDetectionTypeAutoFocus = 100, CNDetectionTypeFixedFocus = 101, CNDetectionTypeCustom = 102
};

@interface CNDecision : NSObject <NSCopying>
- (instancetype)initWithTime:(CMTime)time detectionID:(CNDetectionID)identifier strong:(BOOL)strong;
- (instancetype)initWithTime:(CMTime)time detectionGroupID:(CNDetectionGroupID)identifier strong:(BOOL)strong;
@property(readonly) CMTime time;
@property(readonly) CNDetectionID detectionID;
@property(readonly) CNDetectionGroupID detectionGroupID;
@property(readonly, getter=isGroupDecision) BOOL groupDecision;
@property(readonly, getter=isStrongDecision) BOOL strongDecision;
@property(readonly, getter=isUserDecision) BOOL userDecision;
@end

@interface CNDetection : NSObject <NSCopying>
- (instancetype)initWithTime:(CMTime)time detectionType:(CNDetectionType)type
              normalizedRect:(CGRect)rect focusDisparity:(float)disparity;
@property(readonly) CMTime time;
@property(readonly) CNDetectionType detectionType;
@property(readonly) CGRect normalizedRect;
@property(readonly) float focusDisparity;
@property(readonly) CNDetectionID detectionID;
@property(readonly) CNDetectionGroupID detectionGroupID;
+ (BOOL)isValidDetectionID:(CNDetectionID)identifier;
+ (BOOL)isValidDetectionGroupID:(CNDetectionGroupID)identifier;
+ (NSString *)accessibilityLabelForDetectionType:(CNDetectionType)type;
+ (float)disparityInNormalizedRect:(CGRect)rect sourceDisparity:(CVPixelBufferRef)disparity
                     detectionType:(CNDetectionType)type priorDisparity:(float)prior;
@end

@interface CNDetectionTrack : NSObject <NSCopying>
@property(readonly) CNDetectionType detectionType;
@property(readonly) CNDetectionID detectionID;
@property(readonly) CNDetectionGroupID detectionGroupID;
@property(readonly, getter=isUserCreated) BOOL userCreated;
@property(readonly, getter=isDiscrete) BOOL discrete;
- (CNDetection *)detectionAtOrBeforeTime:(CMTime)time;
- (CNDetection *)detectionNearestTime:(CMTime)time;
- (NSArray<CNDetection *> *)detectionsInTimeRange:(CMTimeRange)range;
@end

@interface CNFixedDetectionTrack : CNDetectionTrack
- (instancetype)initWithFocusDisparity:(float)disparity;
- (instancetype)initWithOriginalDetection:(CNDetection *)detection;
@property(readonly) float focusDisparity;
@property(readonly, retain) CNDetection *originalDetection;
@end

@interface CNCustomDetectionTrack : CNDetectionTrack
- (instancetype)initWithDetections:(NSArray<CNDetection *> *)detections smooth:(BOOL)smooth;
@end

@protocol MTLCommandQueue;
@interface CNBoundsPrediction : NSObject
@property CGRect normalizedBounds;
@property float confidence;
@end

@interface CNObjectTracker : NSObject
@property(class, readonly) BOOL isSupported;
- (instancetype)initWithCommandQueue:(id<MTLCommandQueue>)queue;
- (CNBoundsPrediction *)findObjectAtPoint:(CGPoint)point sourceImage:(CVPixelBufferRef)image;
- (BOOL)startTrackingAt:(CMTime)time within:(CGRect)bounds sourceImage:(CVPixelBufferRef)image
        sourceDisparity:(CVPixelBufferRef)disparity;
- (CNBoundsPrediction *)continueTrackingAt:(CMTime)time sourceImage:(CVPixelBufferRef)image
                           sourceDisparity:(CVPixelBufferRef)disparity;
- (CNDetectionTrack *)finishDetectionTrack;
- (void)resetDetectionTrack;
@end

@interface CNRenderingSessionAttributes : NSObject
+ (void)loadFromAsset:(AVAsset *)asset
    completionHandler:(void (^)(CNRenderingSessionAttributes *, NSError *))handler;
@property(readonly) NSInteger renderingVersion;
@end

@interface CNRenderingSessionFrameAttributes : NSObject <NSCopying, NSMutableCopying>
- (instancetype)initWithSampleBuffer:(CMSampleBufferRef)sample
                   sessionAttributes:(CNRenderingSessionAttributes *)attributes;
- (instancetype)initWithTimedMetadataGroup:(AVTimedMetadataGroup *)group
                          sessionAttributes:(CNRenderingSessionAttributes *)attributes;
@property float fNumber, focusDisparity;
@end

@interface CNScriptFrame : NSObject <NSCopying>
@property(readonly) CMTime time;
@property(readonly) float focusDisparity;
@property(readonly, retain) CNDetection *focusDetection;
@property(readonly, copy) NSArray<CNDetection *> *allDetections;
- (CNDetection *)detectionForID:(CNDetectionID)identifier;
- (CNDetection *)bestDetectionForGroupID:(CNDetectionGroupID)identifier;
@end

@interface CNScriptChanges : NSObject
- (instancetype)initWithDataRepresentation:(NSData *)data;
@property(readonly, copy) NSData *dataRepresentation;
@property(readonly) float fNumber;
@property(readonly, copy) NSArray<CNDecision *> *userDecisions;
@property(readonly, copy) NSArray<CNDetectionTrack *> *addedDetectionTracks;
@end

@interface CNScript : NSObject
+ (void)loadFromAsset:(AVAsset *)asset changes:(CNScriptChanges *)changes progress:(NSProgress *)progress
   completionHandler:(void (^)(CNScript *, NSError *))handler;
@property(readonly) CMTimeRange timeRange;
@property float fNumber;
@property(readonly, copy) NSArray<CNDetectionTrack *> *addedDetectionTracks;
- (CNScriptFrame *)frameAtTime:(CMTime)time tolerance:(CMTime)tolerance;
- (NSArray<CNScriptFrame *> *)framesInTimeRange:(CMTimeRange)range;
- (CNDecision *)decisionAtTime:(CMTime)time tolerance:(CMTime)tolerance;
- (CNDecision *)decisionBeforeTime:(CMTime)time;
- (CNDecision *)decisionAfterTime:(CMTime)time;
- (CNDecision *)primaryDecisionAtTime:(CMTime)time;
- (NSArray<CNDecision *> *)decisionsInTimeRange:(CMTimeRange)range;
- (NSArray<CNDecision *> *)baseDecisionsInTimeRange:(CMTimeRange)range;
- (NSArray<CNDecision *> *)userDecisionsInTimeRange:(CMTimeRange)range;
- (BOOL)addUserDecision:(CNDecision *)decision;
- (BOOL)removeUserDecision:(CNDecision *)decision;
- (void)removeAllUserDecisions;
- (CNDetectionID)addDetectionTrack:(CNDetectionTrack *)track;
- (BOOL)removeDetectionTrack:(CNDetectionTrack *)track;
- (CNDetectionTrack *)detectionTrackForID:(CNDetectionID)identifier;
- (CNDetectionTrack *)detectionTrackForDecision:(CNDecision *)decision;
- (CNScriptChanges *)changes;
- (CNScriptChanges *)changesTrimmedByTimeRange:(CMTimeRange)range;
- (void)reloadWithChanges:(CNScriptChanges *)changes;
@end
