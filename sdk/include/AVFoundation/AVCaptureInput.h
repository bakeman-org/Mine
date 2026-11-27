/* SPDX-License-Identifier: MIT */
#pragma once
#import <AVFoundation/AVCaptureDevice.h>
@class AVCaptureInput;
@interface AVCaptureInputPort : NSObject
@property(readonly, assign) AVCaptureInput *input;
@property(readonly) AVMediaType mediaType;
@property(readonly) CMFormatDescriptionRef formatDescription;
@property(getter=isEnabled) BOOL enabled;
@end
@interface AVCaptureInput : NSObject
@property(readonly) NSArray<AVCaptureInputPort *> *ports;
@end
@interface AVCaptureDeviceInput : AVCaptureInput
+ (instancetype)deviceInputWithDevice:(AVCaptureDevice *)device error:(NSError **)error;
- (instancetype)initWithDevice:(AVCaptureDevice *)device error:(NSError **)error;
@property(readonly, retain) AVCaptureDevice *device;
@end
