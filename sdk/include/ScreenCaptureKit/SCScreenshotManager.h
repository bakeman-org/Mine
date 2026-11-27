/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <CoreMedia/CoreMedia.h>

@class SCContentFilter, SCStreamConfiguration;

@interface SCScreenshotManager : NSObject
+ (void)captureImageWithFilter:(SCContentFilter * _Nonnull)contentFilter
                 configuration:(SCStreamConfiguration * _Nonnull)configuration
             completionHandler:(void (^ _Nullable)(CGImageRef _Nullable image,
                                                   NSError * _Nullable error))completionHandler;
+ (void)captureSampleBufferWithFilter:(SCContentFilter * _Nonnull)contentFilter
                       configuration:(SCStreamConfiguration * _Nonnull)configuration
                   completionHandler:(void (^ _Nullable)(CMSampleBufferRef _Nullable sample,
                                                         NSError * _Nullable error))completionHandler;
@end
