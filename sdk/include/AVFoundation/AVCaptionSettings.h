/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSString.h>

typedef NSString *AVCaptionSettingsKey __attribute__((swift_wrapper(struct)));
FOUNDATION_EXPORT AVCaptionSettingsKey const AVCaptionMediaTypeKey,AVCaptionMediaSubTypeKey,
    AVCaptionTimeCodeFrameDurationKey,AVCaptionUseDropFrameTimeCodeKey;
