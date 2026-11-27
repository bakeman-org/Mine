/* SPDX-License-Identifier: MIT -- ScreenCaptureKit public interface. */
#pragma once
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#include <dispatch/dispatch.h>

FOUNDATION_EXPORT NSErrorDomain const SCStreamErrorDomain;

typedef NS_ENUM(NSInteger, SCStreamErrorCode) {
    SCStreamErrorUserDeclined = -3801,
    SCStreamErrorFailedToStart = -3802,
    SCStreamErrorMissingEntitlements = -3803,
    SCStreamErrorFailedApplicationConnectionInvalid = -3804,
    SCStreamErrorFailedApplicationConnectionInterrupted = -3805,
    SCStreamErrorFailedNoMatchingApplicationContext = -3806,
    SCStreamErrorAttemptToStartStreamState = -3807,
    SCStreamErrorAttemptToStopStreamState = -3808,
    SCStreamErrorAttemptToUpdateFilterState = -3809,
    SCStreamErrorAttemptToConfigState = -3810,
    SCStreamErrorInternalError = -3811,
    SCStreamErrorInvalidParameter = -3812,
    SCStreamErrorNoWindowList = -3813,
    SCStreamErrorNoDisplayList = -3814,
    SCStreamErrorNoCaptureSource = -3815,
};

typedef NS_ENUM(NSInteger, SCStreamOutputType) {
    SCStreamOutputTypeScreen = 0,
    SCStreamOutputTypeAudio = 1,
    SCStreamOutputTypeMicrophone = 2,
};

@interface SCRunningApplication : NSObject
@property(readonly) NSString *bundleIdentifier;
@property(readonly) NSString *applicationName;
@property(readonly) pid_t processID;
@end

@interface SCWindow : NSObject
@property(readonly) CGWindowID windowID;
@property(readonly) CGRect frame;
@property(readonly) NSString *title;
@property(readonly) NSInteger windowLayer;
@property(readonly) SCRunningApplication *owningApplication;
@property(readonly, getter=isOnScreen) BOOL onScreen;
@property(readonly, getter=isActive) BOOL active;
@end

@interface SCDisplay : NSObject
@property(readonly) CGDirectDisplayID displayID;
@property(readonly) NSInteger width;
@property(readonly) NSInteger height;
@property(readonly) CGRect frame;
@end

@interface SCShareableContent : NSObject
@property(readonly) NSArray<SCWindow *> *windows;
@property(readonly) NSArray<SCDisplay *> *displays;
@property(readonly) NSArray<SCRunningApplication *> *applications;
+ (void)getShareableContentWithCompletionHandler:(void (^)(SCShareableContent *shareableContent, NSError *error))completionHandler;
+ (void)getShareableContentExcludingDesktopWindows:(BOOL)excludeDesktopWindows
                               onScreenWindowsOnly:(BOOL)onScreenWindowsOnly
                                 completionHandler:(void (^)(SCShareableContent *shareableContent, NSError *error))completionHandler;
@end

@interface SCContentFilter : NSObject
@property(readonly) CGRect contentRect;
@property(readonly) float pointPixelScale;
- (instancetype)initWithDesktopIndependentWindow:(SCWindow *)window;
- (instancetype)initWithDisplay:(SCDisplay *)display excludingWindows:(NSArray<SCWindow *> *)excluded;
- (instancetype)initWithDisplay:(SCDisplay *)display includingWindows:(NSArray<SCWindow *> *)includedWindows;
- (instancetype)initWithDisplay:(SCDisplay *)display
          includingApplications:(NSArray<SCRunningApplication *> *)applications
              exceptingWindows:(NSArray<SCWindow *> *)exceptingWindows;
- (instancetype)initWithDisplay:(SCDisplay *)display
          excludingApplications:(NSArray<SCRunningApplication *> *)applications
              exceptingWindows:(NSArray<SCWindow *> *)exceptingWindows;
@end

@interface SCStreamConfiguration : NSObject
@property(nonatomic) size_t width;
@property(nonatomic) size_t height;
@property(nonatomic) CMTime minimumFrameInterval;
@property(nonatomic) OSType pixelFormat;
@property(nonatomic) BOOL scalesToFit;
@property(nonatomic) BOOL showsCursor;
@property(nonatomic) NSInteger queueDepth;
@property(nonatomic) CGRect sourceRect;
@property(nonatomic) CGRect destinationRect;
@property(nonatomic) BOOL capturesAudio;
@property(nonatomic) NSInteger sampleRate;
@property(nonatomic) NSInteger channelCount;
@end

@class SCStream;
@protocol SCStreamDelegate <NSObject>
@optional
- (void)stream:(SCStream *)stream didStopWithError:(NSError *)error;
@end

@protocol SCStreamOutput <NSObject>
@optional
- (void)stream:(SCStream *)stream didOutputSampleBuffer:(CMSampleBufferRef)sampleBuffer ofType:(SCStreamOutputType)type;
@end

@interface SCStream : NSObject
- (instancetype)initWithFilter:(SCContentFilter *)contentFilter
                 configuration:(SCStreamConfiguration *)streamConfig
                      delegate:(id<SCStreamDelegate>)delegate;
- (BOOL)addStreamOutput:(id<SCStreamOutput>)output
                   type:(SCStreamOutputType)type
     sampleHandlerQueue:(dispatch_queue_t)sampleHandlerQueue
                  error:(NSError **)error;
- (BOOL)removeStreamOutput:(id<SCStreamOutput>)output
                      type:(SCStreamOutputType)type
                     error:(NSError **)error;
- (void)startCaptureWithCompletionHandler:(void (^)(NSError *error))completionHandler;
- (void)stopCaptureWithCompletionHandler:(void (^)(NSError *error))completionHandler;
- (void)updateContentFilter:(SCContentFilter *)contentFilter completionHandler:(void (^)(NSError *error))completionHandler;
- (void)updateConfiguration:(SCStreamConfiguration *)streamConfig completionHandler:(void (^)(NSError *error))completionHandler;
@end

#import <ScreenCaptureKit/SCScreenshotManager.h>
