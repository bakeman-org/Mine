/* SPDX-License-Identifier: MIT */
#pragma once
#import "MineAVCaptureInternal.h"
#include <mine/screen_capture_abi.h>
#include <mine/display_abi.h>
@interface AVCaptureInputPort (MineScreenPort)
- (instancetype)mineInitWithInput:(AVCaptureInput *)input mediaType:(AVMediaType)type;
- (void)mineDetach;
- (void)mineRegisterCaptureConnection:(AVCaptureConnection *)connection;
- (void)mineUnregisterCaptureConnection:(AVCaptureConnection *)connection;
@end
@interface AVCaptureScreenInput (MineScreen)
- (void)mineSetSession:(AVCaptureSession *)session;
- (BOOL)mineRequest:(mine_screen_request *)request error:(NSError **)error;
- (void)mineUpdateWidth:(uint32_t)width height:(uint32_t)height;
- (CMFormatDescriptionRef)mineCurrentDescription;
@end
@interface AVCaptureDeviceInput (MineDevice)
- (NSString *)mineAudioIdentifier;
- (NSString *)mineVideoIdentifier;
- (int32_t)mineProbeVideo:(mine_capture_video_format *)format;
@end
@interface AVCaptureAudioDataOutput (MineAudio)
- (BOOL)mineAudioFormat:(mine_capture_audio_format *)format;
@end
@interface AVCaptureSession (MineScreen)
- (BOOL)mineConfigurationAllowed;
- (void)mineRegisterVideoPreview:(AVCaptureVideoPreviewLayer *)layer;
- (void)mineUnregisterVideoPreview:(AVCaptureVideoPreviewLayer *)layer;
@end
@interface AVCaptureConnection (MineConnection)
- (instancetype)mineInitWithInput:(AVCaptureInput *)input output:(AVCaptureOutput *)output
                         session:(AVCaptureSession *)session mediaTypes:(NSArray<NSString *> *)types;
- (instancetype)mineInitWithInput:(AVCaptureInput *)input preview:(AVCaptureVideoPreviewLayer *)preview
                         session:(AVCaptureSession *)session;
- (void)mineDetach;
- (BOOL)mineAllowsMediaType:(AVMediaType)type;
- (void)minePortStateChanged;
@end
@interface AVCaptureOutput (MineDelivery)
- (NSArray<NSString *> *)mineMediaTypes;
- (void)mineAttachInputs:(NSArray<AVCaptureInput *> *)inputs session:(AVCaptureSession *)session;
- (BOOL)mineDeliver:(CMSampleBufferRef)sample;
- (void)mineStopDelivery;
- (void)mineRefreshSynchronizationRoute;
@end
@interface AVCaptureVideoPreviewLayer (MineDelivery)
- (void)mineAttachVideoInput:(AVCaptureInput *)input session:(AVCaptureSession *)session;
- (void)mineDisplayCaptureSample:(CMSampleBufferRef)sample fromSession:(AVCaptureSession *)session;
- (void)mineSessionStopped:(AVCaptureSession *)session;
@end
@interface AVSampleBufferDisplayLayer (MineCaptureDisplay)
- (BOOL)mineEnqueueSampleBuffer:(CMSampleBufferRef)sample immediate:(BOOL)immediate;
@end
@interface AVCaptureVideoDataOutput (MineScreen)
- (BOOL)mineApplyToRequest:(mine_screen_request *)request;
- (BOOL)mineAcceptCameraFormat:(const mine_capture_video_format *)format minimum:(CMTime *)minimum;
- (void)mineDrain;
@end
static inline AVMediaType mineCaptureSampleType(CMSampleBufferRef sample) {
    CMFormatDescriptionRef format=CMSampleBufferGetFormatDescription(sample);
    uint32_t type=format ? CMFormatDescriptionGetMediaType(format) : 0;
    return type=='vide' ? AVMediaTypeVideo : type=='soun' ? AVMediaTypeAudio : nil;
}
