/* SPDX-License-Identifier: MIT -- MetalFX framework public interface. */
#pragma once
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>

typedef NS_ENUM(NSInteger, MTLFXSpatialScalerColorProcessingMode) {
    MTLFXSpatialScalerColorProcessingModePerceptual = 0,
    MTLFXSpatialScalerColorProcessingModeLinear = 1,
    MTLFXSpatialScalerColorProcessingModeHDR = 2,
};

@protocol MTLFXSpatialScaler <NSObject>
@property(nonatomic, readonly) MTLTextureUsage colorTextureUsage;
@property(nonatomic, readonly) MTLTextureUsage outputTextureUsage;
@property(nonatomic) NSUInteger inputContentWidth;
@property(nonatomic) NSUInteger inputContentHeight;
@property(nonatomic, retain) MTLTexture *colorTexture;
@property(nonatomic, retain) MTLTexture *outputTexture;
@property(nonatomic, readonly) MTLPixelFormat colorTextureFormat;
@property(nonatomic, readonly) MTLPixelFormat outputTextureFormat;
@property(nonatomic, readonly) NSUInteger inputWidth;
@property(nonatomic, readonly) NSUInteger inputHeight;
@property(nonatomic, readonly) NSUInteger outputWidth;
@property(nonatomic, readonly) NSUInteger outputHeight;
@property(nonatomic, readonly) MTLFXSpatialScalerColorProcessingMode colorProcessingMode;
@property(nonatomic, retain) id<MTLFence> fence;
- (void)encodeToCommandBuffer:(MTLCommandBuffer *)commandBuffer;
@end

@interface MTLFXSpatialScalerDescriptor : NSObject <NSCopying>
@property(nonatomic) MTLPixelFormat colorTextureFormat;
@property(nonatomic) MTLPixelFormat outputTextureFormat;
@property(nonatomic) NSUInteger inputWidth;
@property(nonatomic) NSUInteger inputHeight;
@property(nonatomic) NSUInteger outputWidth;
@property(nonatomic) NSUInteger outputHeight;
@property(nonatomic) MTLFXSpatialScalerColorProcessingMode colorProcessingMode;
- (id<MTLFXSpatialScaler>)newSpatialScalerWithDevice:(id<MTLDevice>)device;
+ (BOOL)supportsDevice:(id<MTLDevice>)device;
@end

@protocol MTLFXTemporalScaler <NSObject>
@property(nonatomic, readonly) MTLTextureUsage colorTextureUsage;
@property(nonatomic, readonly) MTLTextureUsage depthTextureUsage;
@property(nonatomic, readonly) MTLTextureUsage motionTextureUsage;
@property(nonatomic, readonly) MTLTextureUsage outputTextureUsage;
@property(nonatomic) NSUInteger inputContentWidth;
@property(nonatomic) NSUInteger inputContentHeight;
@property(nonatomic, retain) MTLTexture *colorTexture;
@property(nonatomic, retain) MTLTexture *depthTexture;
@property(nonatomic, retain) MTLTexture *motionTexture;
@property(nonatomic, retain) MTLTexture *outputTexture;
@property(nonatomic, retain) MTLTexture *exposureTexture;
@property(nonatomic, retain) MTLTexture *reactiveMaskTexture;
@property(nonatomic) float preExposure;
@property(nonatomic) float jitterOffsetX;
@property(nonatomic) float jitterOffsetY;
@property(nonatomic) float motionVectorScaleX;
@property(nonatomic) float motionVectorScaleY;
@property(nonatomic) BOOL reset;
@property(nonatomic, getter=isDepthReversed) BOOL depthReversed;
@property(nonatomic, readonly) MTLPixelFormat colorTextureFormat;
@property(nonatomic, readonly) MTLPixelFormat depthTextureFormat;
@property(nonatomic, readonly) MTLPixelFormat motionTextureFormat;
@property(nonatomic, readonly) MTLPixelFormat outputTextureFormat;
@property(nonatomic, readonly) NSUInteger inputWidth;
@property(nonatomic, readonly) NSUInteger inputHeight;
@property(nonatomic, readonly) NSUInteger outputWidth;
@property(nonatomic, readonly) NSUInteger outputHeight;
@property(nonatomic, readonly) float inputContentMinScale;
@property(nonatomic, readonly) float inputContentMaxScale;
@property(nonatomic, retain) id<MTLFence> fence;
- (void)encodeToCommandBuffer:(MTLCommandBuffer *)commandBuffer;
@end

@interface MTLFXTemporalScalerDescriptor : NSObject <NSCopying>
@property(nonatomic) MTLPixelFormat colorTextureFormat;
@property(nonatomic) MTLPixelFormat depthTextureFormat;
@property(nonatomic) MTLPixelFormat motionTextureFormat;
@property(nonatomic) MTLPixelFormat outputTextureFormat;
@property(nonatomic) NSUInteger inputWidth;
@property(nonatomic) NSUInteger inputHeight;
@property(nonatomic) NSUInteger outputWidth;
@property(nonatomic) NSUInteger outputHeight;
@property(nonatomic, getter=isAutoExposureEnabled) BOOL autoExposureEnabled;
@property(nonatomic, getter=isInputContentPropertiesEnabled) BOOL inputContentPropertiesEnabled;
@property(nonatomic) float inputContentMinScale;
@property(nonatomic) float inputContentMaxScale;
@property(nonatomic, getter=isReactiveMaskTextureEnabled) BOOL reactiveMaskTextureEnabled;
@property(nonatomic) MTLPixelFormat reactiveMaskTextureFormat;
- (id<MTLFXTemporalScaler>)newTemporalScalerWithDevice:(id<MTLDevice>)device;
+ (BOOL)supportsDevice:(id<MTLDevice>)device;
+ (float)supportedInputContentMinScaleForDevice:(id<MTLDevice>)device;
+ (float)supportedInputContentMaxScaleForDevice:(id<MTLDevice>)device;
@end
