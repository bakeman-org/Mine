/* SPDX-License-Identifier: MIT */
#pragma once
#import <QuartzCore/CALayer.h>
#import <CoreVideo/CoreVideo.h>

extern NSString *const kCARendererColorSpace;
extern NSString *const kCARendererMetalCommandQueue;

@interface CARenderer : NSObject
+ (instancetype)rendererWithCGLContext:(void *)context options:(NSDictionary *)options;
+ (instancetype)rendererWithMTLTexture:(MTLTexture *)texture options:(NSDictionary *)options;
@property(nonatomic,retain) CALayer *layer;
@property(nonatomic) CGRect bounds;
- (void)beginFrameAtTime:(CFTimeInterval)time timeStamp:(CVTimeStamp *)timeStamp;
- (CGRect)updateBounds;
- (void)addUpdateRect:(CGRect)rect;
- (void)render;
- (CFTimeInterval)nextFrameTime;
- (void)endFrame;
- (void)setDestination:(MTLTexture *)texture;
@end
