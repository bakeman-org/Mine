/* SPDX-License-Identifier: MIT */
#pragma once
#import <AVFoundation/AVCaption.h>
#import <Foundation/NSArray.h>

@interface AVCaptionRendererScene : NSObject <NSCopying>
@property(nonatomic,readonly) CMTimeRange timeRange;
@property(nonatomic,readonly) BOOL hasActiveCaptions;
@property(nonatomic,readonly) BOOL needsPeriodicRefresh;
@end

@interface AVCaptionRenderer : NSObject
@property(nonatomic,copy) NSArray<AVCaption *> *captions;
@property(nonatomic) CGRect bounds;
- (NSArray<AVCaptionRendererScene *> *)captionSceneChangesInRange:(CMTimeRange)range;
- (void)renderInContext:(CGContextRef)context forTime:(CMTime)time;
@end
