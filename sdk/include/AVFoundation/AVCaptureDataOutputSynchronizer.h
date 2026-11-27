/* SPDX-License-Identifier: MIT */
#pragma once
#import <AVFoundation/AVCaptureOutput.h>

@class AVCaptureDataOutputSynchronizer, AVCaptureSynchronizedDataCollection;

@protocol AVCaptureDataOutputSynchronizerDelegate <NSObject>
- (void)dataOutputSynchronizer:(AVCaptureDataOutputSynchronizer *)synchronizer
    didOutputSynchronizedDataCollection:(AVCaptureSynchronizedDataCollection *)synchronizedDataCollection;
@end

@interface AVCaptureDataOutputSynchronizer : NSObject
- (instancetype)initWithDataOutputs:(NSArray<AVCaptureOutput *> *)dataOutputs;
@property(readonly) NSArray<AVCaptureOutput *> *dataOutputs;
@property(readonly,weak) id<AVCaptureDataOutputSynchronizerDelegate> delegate;
@property(readonly) dispatch_queue_t delegateCallbackQueue;
- (void)setDelegate:(id<AVCaptureDataOutputSynchronizerDelegate>)delegate
              queue:(dispatch_queue_t)delegateCallbackQueue;
@end

@interface AVCaptureSynchronizedData : NSObject
@property(readonly) CMTime timestamp;
@end

@interface AVCaptureSynchronizedSampleBufferData : AVCaptureSynchronizedData
@property(readonly) CMSampleBufferRef sampleBuffer;
@property(readonly) BOOL sampleBufferWasDropped;
@property(readonly) AVCaptureOutputDataDroppedReason droppedReason;
@end

@interface AVCaptureSynchronizedDataCollection : NSObject <NSFastEnumeration>
@property(readonly) NSUInteger count;
- (AVCaptureSynchronizedData *)synchronizedDataForCaptureOutput:(AVCaptureOutput *)captureOutput;
- (AVCaptureSynchronizedData *)objectForKeyedSubscript:(AVCaptureOutput *)captureOutput;
@end
