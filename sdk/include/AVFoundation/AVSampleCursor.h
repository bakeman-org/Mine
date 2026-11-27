/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>
#import <CoreMedia/CoreMedia.h>

#pragma pack(push, 4)
typedef struct {
    BOOL sampleIsFullSync, sampleIsPartialSync, sampleIsDroppable;
} AVSampleCursorSyncInfo;
typedef struct {
    BOOL sampleIndicatesWhetherItHasDependentSamples, sampleHasDependentSamples;
    BOOL sampleIndicatesWhetherItDependsOnOthers, sampleDependsOnOthers;
    BOOL sampleIndicatesWhetherItHasRedundantCoding, sampleHasRedundantCoding;
} AVSampleCursorDependencyInfo;
typedef struct {
    int64_t offset, length;
} AVSampleCursorStorageRange;
typedef struct {
    int64_t chunkSampleCount;
    BOOL chunkHasUniformSampleSizes, chunkHasUniformSampleDurations, chunkHasUniformFormatDescriptions;
} AVSampleCursorChunkInfo;
#pragma pack(pop)

@interface AVSampleCursor : NSObject <NSCopying>
@property(nonatomic, readonly) CMTime decodeTimeStamp;
@property(nonatomic, readonly) CMTime presentationTimeStamp;
@property(nonatomic, readonly) CMTime currentSampleDuration;
@property(nonatomic, readonly) AVSampleCursorSyncInfo currentSampleSyncInfo;
@property(nonatomic, readonly) AVSampleCursorDependencyInfo currentSampleDependencyInfo;
@property(nonatomic, readonly, copy) NSDictionary *currentSampleDependencyAttachments;
@property(nonatomic, readonly) NSInteger samplesRequiredForDecoderRefresh;
@property(nonatomic, readonly) AVSampleCursorChunkInfo currentChunkInfo;
@property(nonatomic, readonly) AVSampleCursorStorageRange currentChunkStorageRange;
@property(nonatomic, readonly) AVSampleCursorStorageRange currentSampleStorageRange;
@property(nonatomic, readonly, copy) NSURL *currentChunkStorageURL;
@property(nonatomic, readonly) int64_t currentSampleIndexInChunk;
- (int64_t)stepInDecodeOrderByCount:(int64_t)count;
- (int64_t)stepInPresentationOrderByCount:(int64_t)count;
- (CMTime)stepByDecodeTime:(CMTime)time wasPinned:(BOOL *)pinned;
- (CMTime)stepByPresentationTime:(CMTime)time wasPinned:(BOOL *)pinned;
- (CMFormatDescriptionRef)copyCurrentSampleFormatDescription __attribute__((cf_returns_retained));
- (NSComparisonResult)comparePositionInDecodeOrderWithPositionOfCursor:(AVSampleCursor *)cursor;
- (BOOL)samplesWithEarlierDecodeTimeStampsMayHaveLaterPresentationTimeStampsThanCursor:(AVSampleCursor *)cursor;
- (BOOL)samplesWithLaterDecodeTimeStampsMayHaveEarlierPresentationTimeStampsThanCursor:(AVSampleCursor *)cursor;
@end
