/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>
#import <CoreMedia/CoreMedia.h>

typedef NSString *AVMediaType;
FOUNDATION_EXPORT AVMediaType const AVMediaTypeAudio, AVMediaTypeVideo, AVMediaTypeMuxed;
typedef NSString *AVCaptureDeviceType __attribute__((swift_wrapper(struct)));
FOUNDATION_EXPORT AVCaptureDeviceType const AVCaptureDeviceTypeExternal;
FOUNDATION_EXPORT AVCaptureDeviceType const AVCaptureDeviceTypeExternalUnknown;
FOUNDATION_EXPORT AVCaptureDeviceType const AVCaptureDeviceTypeBuiltInWideAngleCamera;
FOUNDATION_EXPORT AVCaptureDeviceType const AVCaptureDeviceTypeMicrophone;
FOUNDATION_EXPORT AVCaptureDeviceType const AVCaptureDeviceTypeBuiltInMicrophone;
typedef NSInteger AVAuthorizationStatus;
enum { AVAuthorizationStatusNotDetermined=0, AVAuthorizationStatusRestricted=1,
       AVAuthorizationStatusDenied=2, AVAuthorizationStatusAuthorized=3 };
typedef NSInteger AVCaptureDevicePosition;
enum { AVCaptureDevicePositionUnspecified=0, AVCaptureDevicePositionBack=1,
       AVCaptureDevicePositionFront=2 };

@interface AVFrameRateRange : NSObject
@property(readonly) double minFrameRate, maxFrameRate;
@property(readonly) CMTime minFrameDuration, maxFrameDuration;
@end

@interface AVCaptureDeviceFormat : NSObject
@property(readonly) AVMediaType mediaType;
@property(readonly) CMFormatDescriptionRef formatDescription;
@property(readonly) NSArray<AVFrameRateRange *> *videoSupportedFrameRateRanges;
@end

@interface AVCaptureDevice : NSObject
+ (NSArray<AVCaptureDevice *> *)devices;
+ (NSArray<AVCaptureDevice *> *)devicesWithMediaType:(AVMediaType)type;
+ (AVCaptureDevice *)defaultDeviceWithMediaType:(AVMediaType)type;
+ (AVCaptureDevice *)defaultDeviceWithDeviceType:(AVCaptureDeviceType)deviceType
    mediaType:(AVMediaType)mediaType position:(AVCaptureDevicePosition)position;
+ (AVCaptureDevice *)deviceWithUniqueID:(NSString *)uniqueID;
+ (AVAuthorizationStatus)authorizationStatusForMediaType:(AVMediaType)type;
+ (void)requestAccessForMediaType:(AVMediaType)type completionHandler:(void (^)(BOOL granted))handler;
- (BOOL)hasMediaType:(AVMediaType)type;
@property(readonly) NSString *uniqueID, *localizedName, *modelID;
@property(readonly,getter=isInUseByAnotherApplication) BOOL inUseByAnotherApplication;
@property(readonly, getter=isConnected) BOOL connected;
@property(readonly) AVCaptureDevicePosition position;
@property(readonly) AVCaptureDeviceType deviceType;
@property(readonly) NSArray<AVCaptureDeviceFormat *> *formats;
@property(retain) AVCaptureDeviceFormat *activeFormat;
@property CMTime activeVideoMinFrameDuration, activeVideoMaxFrameDuration;
- (BOOL)lockForConfiguration:(NSError **)error;
- (void)unlockForConfiguration;
@end

@interface AVCaptureDeviceDiscoverySession : NSObject
+ (instancetype)discoverySessionWithDeviceTypes:(NSArray<AVCaptureDeviceType> *)deviceTypes
    mediaType:(nullable AVMediaType)mediaType position:(AVCaptureDevicePosition)position;
@property(readonly) NSArray<AVCaptureDevice *> *devices;
@end
