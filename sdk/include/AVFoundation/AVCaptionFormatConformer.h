/* SPDX-License-Identifier: MIT */
#pragma once
#import <AVFoundation/AVCaption.h>
#import <AVFoundation/AVCaptionSettings.h>
#import <Foundation/NSError.h>

@interface AVCaptionFormatConformer : NSObject
- (instancetype)initWithConversionSettings:(NSDictionary<AVCaptionSettingsKey,id> *)settings;
@property(nonatomic) BOOL conformsCaptionsToTimeRange;
- (AVCaption *)conformedCaptionForCaption:(AVCaption *)caption error:(NSError **)error;
@end
