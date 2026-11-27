/* SPDX-License-Identifier: MIT */
#pragma once
#import <AVFoundation/AVCaptureOutput.h>
#import <CoreGraphics/CGImage.h>

typedef NS_ENUM(NSInteger, AVCaptureFlashMode) {
    AVCaptureFlashModeOff = 0,
    AVCaptureFlashModeOn,
    AVCaptureFlashModeAuto,
};

@interface AVCapturePhotoSettings : NSObject
+ (instancetype)photoSettings;
+ (instancetype)photoSettingsWithFormat:(nullable NSDictionary<NSString *, id> *)format;
+ (instancetype)photoSettingsFromPhotoSettings:(AVCapturePhotoSettings *)settings;
@property(readonly) int64_t uniqueID;
@property(readonly, copy) NSDictionary<NSString *, id> *format;
@property(nonatomic) AVCaptureFlashMode flashMode;
@end

@interface AVCaptureResolvedPhotoSettings : NSObject
@property(readonly) int64_t uniqueID;
@property(readonly) CMVideoDimensions photoDimensions;
@property(readonly) NSInteger expectedPhotoCount;
@end

@interface AVCapturePhoto : NSObject
@property(readonly) AVCaptureResolvedPhotoSettings *resolvedSettings;
@property(readonly) NSInteger photoCount;
@property(readonly) CMTime timestamp;
@property(readonly, nullable) CVPixelBufferRef pixelBuffer;
@property(readonly, getter=isRawPhoto) BOOL rawPhoto;
- (nullable NSData *)fileDataRepresentation;
- (nullable CGImageRef)CGImageRepresentation __attribute__((cf_returns_not_retained));
@end

@class AVCapturePhotoOutput;
@protocol AVCapturePhotoCaptureDelegate <NSObject>
@optional
- (void)captureOutput:(AVCapturePhotoOutput *)output
    willBeginCaptureForResolvedSettings:(AVCaptureResolvedPhotoSettings *)resolvedSettings;
- (void)captureOutput:(AVCapturePhotoOutput *)output
    willCapturePhotoForResolvedSettings:(AVCaptureResolvedPhotoSettings *)resolvedSettings;
- (void)captureOutput:(AVCapturePhotoOutput *)output
    didCapturePhotoForResolvedSettings:(AVCaptureResolvedPhotoSettings *)resolvedSettings;
- (void)captureOutput:(AVCapturePhotoOutput *)output didFinishProcessingPhoto:(AVCapturePhoto *)photo
    error:(nullable NSError *)error;
- (void)captureOutput:(AVCapturePhotoOutput *)output
    didFinishCaptureForResolvedSettings:(AVCaptureResolvedPhotoSettings *)resolvedSettings
    error:(nullable NSError *)error;
@end

@interface AVCapturePhotoOutput : AVCaptureOutput
@property(readonly) NSArray<NSString *> *availablePhotoCodecTypes;
@property(readonly) NSArray<NSNumber *> *availablePhotoPixelFormatTypes;
@property(readonly) NSArray<NSNumber *> *supportedFlashModes;
- (void)capturePhotoWithSettings:(AVCapturePhotoSettings *)settings
    delegate:(id<AVCapturePhotoCaptureDelegate>)delegate;
@end
