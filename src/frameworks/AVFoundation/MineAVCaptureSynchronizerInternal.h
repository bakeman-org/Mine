/* SPDX-License-Identifier: MIT */
#pragma once
#import <AVFoundation/AVCaptureDataOutputSynchronizer.h>

CMSampleBufferRef MineAVCaptureCopyDroppedSample(CMSampleBufferRef sample,AVCaptureOutputDataDroppedReason reason);

@interface AVCaptureOutput (MineSynchronizerRoute)
- (BOOL)mineInstallSynchronizer:(AVCaptureDataOutputSynchronizer *)synchronizer;
- (void)mineRemoveSynchronizer:(AVCaptureDataOutputSynchronizer *)synchronizer;
- (BOOL)mineSynchronizerRouteActive;
@end

@interface AVCaptureDataOutputSynchronizer (MineSynchronizerIngress)
- (void)mineReceiveSample:(CMSampleBufferRef)sample fromOutput:(AVCaptureOutput *)output
                   reason:(AVCaptureOutputDataDroppedReason)reason;
- (void)mineOutput:(AVCaptureOutput *)output setActive:(BOOL)active;
- (void)mineOutputStopped:(AVCaptureOutput *)output;
@end
