/* SPDX-License-Identifier: MIT */
#pragma once
#import <AVFoundation/AVCaptureInput.h>
#import <CoreGraphics/CoreGraphics.h>
@interface AVCaptureScreenInput : AVCaptureInput
- (instancetype)initWithDisplayID:(CGDirectDisplayID)displayID;
@property CMTime minFrameDuration;
@property CGRect cropRect;
@property CGFloat scaleFactor;
@property BOOL capturesCursor,capturesMouseClicks,removesDuplicateFrames;
@end
