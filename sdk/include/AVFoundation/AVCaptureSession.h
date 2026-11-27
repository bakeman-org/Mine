/* SPDX-License-Identifier: MIT */
#pragma once
#import <AVFoundation/AVCaptureOutput.h>
@interface AVCaptureSession : NSObject
@property(copy) NSString *sessionPreset;
@property(readonly) NSArray<AVCaptureInput *> *inputs;
@property(readonly) NSArray<AVCaptureOutput *> *outputs;
@property(readonly) NSArray<AVCaptureConnection *> *connections;
@property(readonly,getter=isRunning) BOOL running;
@property(readonly,getter=isInterrupted) BOOL interrupted;
@property(nonatomic,readonly,nullable) CMClockRef synchronizationClock;
@property(nonatomic,readonly,nullable) CMClockRef masterClock;
- (BOOL)canSetSessionPreset:(NSString *)preset;
- (BOOL)canAddInput:(AVCaptureInput *)input;
- (BOOL)canAddOutput:(AVCaptureOutput *)output;
- (void)addInput:(AVCaptureInput *)input;
- (void)removeInput:(AVCaptureInput *)input;
- (void)addOutput:(AVCaptureOutput *)output;
- (void)removeOutput:(AVCaptureOutput *)output;
- (void)beginConfiguration;
- (void)commitConfiguration;
- (void)startRunning;
- (void)stopRunning;
@end
