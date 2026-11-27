/* SPDX-License-Identifier: MIT */
#pragma once
#import <AVFoundation/AVCaptureInput.h>
#include <dispatch/dispatch.h>
@class AVCaptureSession,AVCaptureOutput,AVCaptureConnection,AVCaptureVideoPreviewLayer,AVCaptureFileOutput;
@interface AVCaptureConnection : NSObject
@property(readonly) NSArray<AVCaptureInputPort *> *inputPorts;
@property(readonly,assign) AVCaptureOutput *output;
@property(readonly,assign) AVCaptureVideoPreviewLayer *videoPreviewLayer;
@property(getter=isEnabled) BOOL enabled;
@property(readonly,getter=isActive) BOOL active;
@property CMTime videoMinFrameDuration,videoMaxFrameDuration;
@end
typedef NS_ENUM(NSInteger, AVCaptureOutputDataDroppedReason) {
    AVCaptureOutputDataDroppedReasonNone = 0,
    AVCaptureOutputDataDroppedReasonLateData = 1,
    AVCaptureOutputDataDroppedReasonOutOfBuffers = 2,
    AVCaptureOutputDataDroppedReasonDiscontinuity = 3
};
@interface AVCaptureOutput : NSObject
@property(readonly) NSArray<AVCaptureConnection *> *connections;
- (AVCaptureConnection *)connectionWithMediaType:(AVMediaType)mediaType;
@end
@protocol AVCaptureAudioDataOutputSampleBufferDelegate <NSObject>
@optional
- (void)captureOutput:(AVCaptureOutput *)output didOutputSampleBuffer:(CMSampleBufferRef)sampleBuffer fromConnection:(AVCaptureConnection *)connection;
@end
@interface AVCaptureAudioDataOutput : AVCaptureOutput
@property(copy) NSDictionary *audioSettings;
@property(readonly,assign) id<AVCaptureAudioDataOutputSampleBufferDelegate> sampleBufferDelegate;
@property(readonly) dispatch_queue_t sampleBufferCallbackQueue;
- (void)setSampleBufferDelegate:(id<AVCaptureAudioDataOutputSampleBufferDelegate>)delegate queue:(dispatch_queue_t)queue;
- (NSArray<NSNumber *> *)availableAudioSampleRates;
- (NSArray<NSNumber *> *)availableAudioChannelNumbers;
@end
@interface AVCaptureAudioPreviewOutput : AVCaptureOutput
@property(nonatomic) float volume;
@property(nonatomic,copy) NSString *outputDeviceUniqueID;
@end
@protocol AVCaptureFileOutputRecordingDelegate <NSObject>
@optional
- (void)captureOutput:(AVCaptureFileOutput *)output didStartRecordingToOutputFileAtURL:(NSURL *)url
       fromConnections:(NSArray<AVCaptureConnection *> *)connections;
- (void)captureOutput:(AVCaptureFileOutput *)output didPauseRecordingToOutputFileAtURL:(NSURL *)url
       fromConnections:(NSArray<AVCaptureConnection *> *)connections;
- (void)captureOutput:(AVCaptureFileOutput *)output didResumeRecordingToOutputFileAtURL:(NSURL *)url
       fromConnections:(NSArray<AVCaptureConnection *> *)connections;
@required
- (void)captureOutput:(AVCaptureFileOutput *)output didFinishRecordingToOutputFileAtURL:(NSURL *)url
       fromConnections:(NSArray<AVCaptureConnection *> *)connections error:(NSError *)error;
@end
@interface AVCaptureFileOutput : AVCaptureOutput
@property(readonly,getter=isRecording) BOOL recording;
@property(readonly,getter=isRecordingPaused) BOOL recordingPaused;
@property(readonly,copy) NSURL *outputFileURL;
@property(readonly) CMTime recordedDuration;
@property(readonly) int64_t recordedFileSize;
@property CMTime maxRecordedDuration;
@property int64_t maxRecordedFileSize;
- (void)startRecordingToOutputFileURL:(NSURL *)url recordingDelegate:(id<AVCaptureFileOutputRecordingDelegate>)delegate;
- (void)stopRecording;
- (void)pauseRecording;
- (void)resumeRecording;
@end
@interface AVCaptureMovieFileOutput : AVCaptureFileOutput
@property(nonatomic,copy) NSArray *metadata;
@property(nonatomic) CMTime movieFragmentInterval;
@property(readonly,copy) NSArray<NSString *> *availableVideoCodecTypes;
- (NSArray<NSString *> *)supportedOutputSettingsKeysForConnection:(AVCaptureConnection *)connection;
- (NSDictionary *)outputSettingsForConnection:(AVCaptureConnection *)connection;
- (void)setOutputSettings:(NSDictionary *)settings forConnection:(AVCaptureConnection *)connection;
@end
@protocol AVCaptureVideoDataOutputSampleBufferDelegate <NSObject>
@optional
- (void)captureOutput:(AVCaptureOutput *)output didOutputSampleBuffer:(CMSampleBufferRef)sampleBuffer fromConnection:(AVCaptureConnection *)connection;
- (void)captureOutput:(AVCaptureOutput *)output didDropSampleBuffer:(CMSampleBufferRef)sampleBuffer fromConnection:(AVCaptureConnection *)connection;
@end
@interface AVCaptureVideoDataOutput : AVCaptureOutput
@property(copy) NSDictionary *videoSettings;
@property BOOL alwaysDiscardsLateVideoFrames;
@property CMTime minFrameDuration;
@property(readonly,assign) id<AVCaptureVideoDataOutputSampleBufferDelegate> sampleBufferDelegate;
@property(readonly) dispatch_queue_t sampleBufferCallbackQueue;
@property(readonly) NSArray<NSNumber *> *availableVideoCVPixelFormatTypes;
- (void)setSampleBufferDelegate:(id<AVCaptureVideoDataOutputSampleBufferDelegate>)delegate queue:(dispatch_queue_t)queue;
@end

@interface AVCaptureStillImageOutput : AVCaptureOutput
@property(copy) NSDictionary *outputSettings;
@property(readonly,getter=isCapturingStillImage) BOOL capturingStillImage;
@property(readonly) NSArray *availableImageDataCVPixelFormatTypes, *availableImageDataCodecTypes;
- (void)captureStillImageAsynchronouslyFromConnection:(AVCaptureConnection *)connection
                 completionHandler:(void (^)(CMSampleBufferRef,NSError *))handler;
+ (NSData *)jpegStillImageNSDataRepresentation:(CMSampleBufferRef)sample;
@end
