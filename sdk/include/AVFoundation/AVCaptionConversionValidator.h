/* SPDX-License-Identifier: MIT */
#pragma once
#import <AVFoundation/AVCaption.h>
#import <AVFoundation/AVCaptionSettings.h>
#import <Foundation/NSArray.h>

typedef NSString *AVCaptionConversionAdjustmentType __attribute__((swift_wrapper(struct)));
typedef NSString *AVCaptionConversionWarningType __attribute__((swift_wrapper(struct)));
FOUNDATION_EXPORT AVCaptionConversionAdjustmentType const AVCaptionConversionAdjustmentTypeTimeRange;
FOUNDATION_EXPORT AVCaptionConversionWarningType const AVCaptionConversionWarningTypeExcessMediaData;
typedef enum : NSInteger {
    AVCaptionConversionValidatorStatusUnknown,
    AVCaptionConversionValidatorStatusValidating,
    AVCaptionConversionValidatorStatusCompleted,
    AVCaptionConversionValidatorStatusStopped
} AVCaptionConversionValidatorStatus;

@interface AVCaptionConversionAdjustment : NSObject
@property(readonly) AVCaptionConversionAdjustmentType adjustmentType;
@end

@interface AVCaptionConversionTimeRangeAdjustment : AVCaptionConversionAdjustment
@property(readonly) CMTime startTimeOffset;
@property(readonly) CMTime durationOffset;
@end

@interface AVCaptionConversionWarning : NSObject
@property(readonly) AVCaptionConversionWarningType warningType;
@property(readonly) NSRange rangeOfCaptions;
@property(readonly) AVCaptionConversionAdjustment *adjustment;
@end

@interface AVCaptionConversionValidator : NSObject
- (instancetype)initWithCaptions:(NSArray<AVCaption *> *)captions timeRange:(CMTimeRange)timeRange
    conversionSettings:(NSDictionary<AVCaptionSettingsKey,id> *)settings;
+ (instancetype)captionConversionValidatorWithCaptions:(NSArray<AVCaption *> *)captions timeRange:(CMTimeRange)timeRange
    conversionSettings:(NSDictionary<AVCaptionSettingsKey,id> *)settings;
@property(readonly,copy) NSArray<AVCaption *> *captions;
@property(readonly) CMTimeRange timeRange;
@property(readonly,copy) NSArray<AVCaptionConversionWarning *> *warnings;
@property(readonly) AVCaptionConversionValidatorStatus status;
- (void)validateCaptionConversionWithWarningHandler:(void (^)(AVCaptionConversionWarning *warning))handler;
- (void)stopValidating;
@end
