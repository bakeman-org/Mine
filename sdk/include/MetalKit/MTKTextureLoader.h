/* SPDX-License-Identifier: MIT */
#pragma once
#import <Metal/Metal.h>
#import <CoreGraphics/CGImage.h>

typedef NSString *MTKTextureLoaderOption __attribute__((swift_wrapper(struct)));
typedef NSString *MTKTextureLoaderOrigin __attribute__((swift_wrapper(struct)));
typedef void (^MTKTextureLoaderCallback)(MTLTexture *texture, NSError *error);
FOUNDATION_EXPORT NSString *const MTKTextureLoaderErrorDomain;
FOUNDATION_EXPORT NSString *const MTKTextureLoaderErrorKey;
FOUNDATION_EXPORT MTKTextureLoaderOption const MTKTextureLoaderOptionSRGB, MTKTextureLoaderOptionGenerateMipmaps,
    MTKTextureLoaderOptionAllocateMipmaps, MTKTextureLoaderOptionTextureUsage, MTKTextureLoaderOptionTextureCPUCacheMode,
    MTKTextureLoaderOptionTextureStorageMode, MTKTextureLoaderOptionOrigin, MTKTextureLoaderOptionCubeLayout;
FOUNDATION_EXPORT MTKTextureLoaderOrigin const MTKTextureLoaderOriginTopLeft, MTKTextureLoaderOriginBottomLeft,
    MTKTextureLoaderOriginFlippedVertically;

@interface MTKTextureLoader : NSObject
- (instancetype)initWithDevice:(id<MTLDevice>)device;
@property(readonly,retain) id<MTLDevice> device;
- (MTLTexture *)newTextureWithCGImage:(CGImageRef)image options:(NSDictionary<MTKTextureLoaderOption,id> *)options
    error:(NSError **)error;
- (MTLTexture *)newTextureWithData:(NSData *)data options:(NSDictionary<MTKTextureLoaderOption,id> *)options
    error:(NSError **)error;
- (MTLTexture *)newTextureWithContentsOfURL:(NSURL *)URL options:(NSDictionary<MTKTextureLoaderOption,id> *)options
    error:(NSError **)error;
- (void)newTextureWithCGImage:(CGImageRef)image options:(NSDictionary<MTKTextureLoaderOption,id> *)options
    completionHandler:(MTKTextureLoaderCallback)completion;
- (void)newTextureWithData:(NSData *)data options:(NSDictionary<MTKTextureLoaderOption,id> *)options
    completionHandler:(MTKTextureLoaderCallback)completion;
- (void)newTextureWithContentsOfURL:(NSURL *)URL options:(NSDictionary<MTKTextureLoaderOption,id> *)options
    completionHandler:(MTKTextureLoaderCallback)completion;
@end
