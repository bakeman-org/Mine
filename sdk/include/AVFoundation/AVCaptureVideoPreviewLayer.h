/* SPDX-License-Identifier: MIT */
#pragma once
#import <AVFoundation/AVCaptureSession.h>
#import <AVFoundation/AVSampleBufferDisplayLayer.h>

@interface AVCaptureVideoPreviewLayer : CALayer
+ (instancetype)layerWithSession:(AVCaptureSession *)session;
+ (instancetype)layerWithSessionWithNoConnection:(AVCaptureSession *)session;
- (instancetype)initWithSession:(AVCaptureSession *)session;
- (instancetype)initWithSessionWithNoConnection:(AVCaptureSession *)session;
@property(nonatomic,retain) AVCaptureSession *session;
- (void)setSessionWithNoConnection:(AVCaptureSession *)session;
@property(nonatomic,copy) AVLayerVideoGravity videoGravity;
@property(readonly,getter=isPreviewing) BOOL previewing;
@property(readonly,retain) AVCaptureConnection *connection;
- (CGPoint)pointForCaptureDevicePointOfInterest:(CGPoint)point;
- (CGPoint)captureDevicePointOfInterestForPoint:(CGPoint)point;
- (CGRect)rectForMetadataOutputRectOfInterest:(CGRect)rect;
- (CGRect)metadataOutputRectOfInterestForRect:(CGRect)rect;
@end
