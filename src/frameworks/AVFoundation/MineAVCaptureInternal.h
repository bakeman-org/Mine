/* SPDX-License-Identifier: MIT */
#pragma once
#import <AVFoundation/AVFoundation.h>
#include <mine/capture_abi.h>
NSError *MineCaptureError(int32_t status, AVCaptureDevice *device, NSString *operation);
static inline __attribute__((noreturn)) void MineAVCaptureRaise(NSExceptionName name,NSString *reason) {
    @throw [NSException exceptionWithName:name reason:reason userInfo:nil];
}
@interface AVCaptureDevice (MineCapture)
- (int)mineCaptureKind;
@end
@interface AVCaptureDeviceFormat (MineCapture)
- (instancetype)mineInitWithIdentifier:(NSString *)identifier format:(const mine_capture_video_format *)format;
- (const mine_capture_video_format *)mineNativeFormat;
- (NSString *)mineDeviceIdentifier;
- (void)mineAddFrameRate:(const mine_capture_video_format *)format;
@end
