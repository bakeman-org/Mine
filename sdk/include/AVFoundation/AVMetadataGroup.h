/* SPDX-License-Identifier: MIT */
#pragma once
#import <AVFoundation/AVMetadataItem.h>

@interface AVMetadataGroup : NSObject
@property(nonatomic, readonly, copy) NSArray<AVMetadataItem *> *items;
@end

@interface AVTimedMetadataGroup : AVMetadataGroup <NSCopying,NSMutableCopying>
- (instancetype)initWithItems:(NSArray<AVMetadataItem *> *)items timeRange:(CMTimeRange)range;
- (instancetype)initWithSampleBuffer:(CMSampleBufferRef)sample;
- (CMMetadataFormatDescriptionRef)copyFormatDescription __attribute__((cf_returns_retained));
@property(nonatomic, readonly) CMTimeRange timeRange;
@end

@interface AVMutableTimedMetadataGroup : AVTimedMetadataGroup
@property(nonatomic, copy) NSArray<AVMetadataItem *> *items;
@property(nonatomic) CMTimeRange timeRange;
@end

@interface AVDateRangeMetadataGroup : AVMetadataGroup <NSCopying,NSMutableCopying>
- (instancetype)initWithItems:(NSArray<AVMetadataItem *> *)items startDate:(NSDate *)startDate endDate:(NSDate *)endDate;
@property(nonatomic, readonly, copy) NSDate *startDate;
@property(nonatomic, readonly, copy) NSDate *endDate;
@end

@interface AVMutableDateRangeMetadataGroup : AVDateRangeMetadataGroup
@property(nonatomic, copy) NSArray<AVMetadataItem *> *items;
@property(nonatomic, copy) NSDate *startDate;
@property(nonatomic, copy) NSDate *endDate;
@end
