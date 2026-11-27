/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>
#import <CoreGraphics/CGImage.h>
#import <CoreVideo/CoreVideo.h>

CGImageRef MineCaptureCopyFrameImage(CVPixelBufferRef pixel);
NSData *MineCaptureJPEGData(CVPixelBufferRef pixel, NSNumber *quality);
