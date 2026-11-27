/* SPDX-License-Identifier: MIT -- MetalFX GPU spatial and temporal reconstruction. */
#import <MetalFX/MetalFX.h>
#include <mine/metal_abi.h>
#include <math.h>

@protocol MineMetalFXDevice
- (BOOL)mineSupportsTemporalScale;
- (id)mineNewTemporalContext:(const mine_metal_temporal_descriptor *)descriptor;
@end

@interface MTLCommandBuffer (MineMetalFXScale)
- (BOOL)mineEncodeSpatialScaleSource:(MTLTexture *)source destination:(MTLTexture *)destination
                               width:(uint32_t)width height:(uint32_t)height;
- (BOOL)mineEncodeTemporalContext:(id)context color:(MTLTexture *)color depth:(MTLTexture *)depth
    motion:(MTLTexture *)motion output:(MTLTexture *)output exposure:(MTLTexture *)exposure
    parameters:(const mine_metal_temporal_parameters *)parameters;
@end

@interface MineMTLFXSpatialScaler : NSObject <MTLFXSpatialScaler> {
    id<MTLDevice> _device;
    MTLTexture *_colorTexture;
    MTLTexture *_outputTexture;
    id<MTLFence> _fence;
    MTLPixelFormat _colorTextureFormat;
    MTLPixelFormat _outputTextureFormat;
    NSUInteger _inputWidth, _inputHeight, _outputWidth, _outputHeight;
    NSUInteger _inputContentWidth, _inputContentHeight;
    MTLFXSpatialScalerColorProcessingMode _colorProcessingMode;
}
- (instancetype)initWithDevice:(id<MTLDevice>)device descriptor:(MTLFXSpatialScalerDescriptor *)descriptor;
@end

@implementation MineMTLFXSpatialScaler
@synthesize colorTexture = _colorTexture, outputTexture = _outputTexture, fence = _fence,
            colorTextureFormat = _colorTextureFormat, outputTextureFormat = _outputTextureFormat,
            inputWidth = _inputWidth, inputHeight = _inputHeight,
            outputWidth = _outputWidth, outputHeight = _outputHeight,
            inputContentWidth = _inputContentWidth, inputContentHeight = _inputContentHeight,
            colorProcessingMode = _colorProcessingMode;

- (instancetype)initWithDevice:(id<MTLDevice>)device descriptor:(MTLFXSpatialScalerDescriptor *)descriptor {
    if ((self = [super init])) {
        _device = [device retain];
        _colorTextureFormat = descriptor.colorTextureFormat;
        _outputTextureFormat = descriptor.outputTextureFormat;
        _inputWidth = descriptor.inputWidth;
        _inputHeight = descriptor.inputHeight;
        _outputWidth = descriptor.outputWidth;
        _outputHeight = descriptor.outputHeight;
        _inputContentWidth = descriptor.inputWidth;
        _inputContentHeight = descriptor.inputHeight;
        _colorProcessingMode = descriptor.colorProcessingMode;
    }
    return self;
}

- (MTLTextureUsage)colorTextureUsage { return MTLTextureUsageShaderRead; }
- (MTLTextureUsage)outputTextureUsage { return MTLTextureUsageRenderTarget; }

- (void)encodeToCommandBuffer:(MTLCommandBuffer *)commandBuffer {
    if (!commandBuffer || commandBuffer.device != _device || _colorTexture.device != _device ||
        _outputTexture.device != _device || _colorTexture == _outputTexture ||
        _colorTexture.pixelFormat != _colorTextureFormat || _outputTexture.pixelFormat != _outputTextureFormat ||
        _colorTexture.width != _inputWidth || _colorTexture.height != _inputHeight ||
        _outputTexture.width != _outputWidth || _outputTexture.height != _outputHeight ||
        !_inputContentWidth || !_inputContentHeight || _inputContentWidth > _inputWidth ||
        _inputContentHeight > _inputHeight || _inputContentWidth > _outputWidth ||
        _inputContentHeight > _outputHeight ||
        (_colorTexture.usage & self.colorTextureUsage) != self.colorTextureUsage ||
        (_outputTexture.usage & self.outputTextureUsage) != self.outputTextureUsage ||
        (_fence && _fence.device != _device)) {
        [NSException raise:NSInvalidArgumentException format:@"Invalid MetalFX spatial scaling textures, content size, or device"];
        return;
    }
    if (![commandBuffer mineEncodeSpatialScaleSource:_colorTexture destination:_outputTexture
            width:(uint32_t)_inputContentWidth height:(uint32_t)_inputContentHeight])
        [NSException raise:NSInvalidArgumentException format:@"MetalFX spatial scaling could not be encoded"];
}

- (void)dealloc {
    [_device release];
    [_colorTexture release];
    [_outputTexture release];
    [_fence release];
    [super dealloc];
}
@end

@implementation MTLFXSpatialScalerDescriptor
@synthesize colorTextureFormat = _colorTextureFormat, outputTextureFormat = _outputTextureFormat,
            inputWidth = _inputWidth, inputHeight = _inputHeight,
            outputWidth = _outputWidth, outputHeight = _outputHeight,
            colorProcessingMode = _colorProcessingMode;

+ (BOOL)supportsDevice:(id<MTLDevice>)device {
    return [device supportsTextureSampleCount:1];
}

- (id)copyWithZone:(NSZone *)zone {
    MTLFXSpatialScalerDescriptor *copy = [[[self class] allocWithZone:zone] init];
    copy.colorTextureFormat = _colorTextureFormat;
    copy.outputTextureFormat = _outputTextureFormat;
    copy.inputWidth = _inputWidth;
    copy.inputHeight = _inputHeight;
    copy.outputWidth = _outputWidth;
    copy.outputHeight = _outputHeight;
    copy.colorProcessingMode = _colorProcessingMode;
    return copy;
}

- (id<MTLFXSpatialScaler>)newSpatialScalerWithDevice:(id<MTLDevice>)device {
    if (![[self class] supportsDevice:device] || !_inputWidth || !_inputHeight || !_outputWidth || !_outputHeight ||
        _inputWidth > UINT32_MAX || _inputHeight > UINT32_MAX || _outputWidth > UINT32_MAX || _outputHeight > UINT32_MAX)
        return nil;
    if (_colorProcessingMode == MTLFXSpatialScalerColorProcessingModeHDR) {
        if (_colorTextureFormat != MTLPixelFormatRGBA16Float || _outputTextureFormat != MTLPixelFormatRGBA16Float)
            return nil;
    } else if ((_colorProcessingMode != MTLFXSpatialScalerColorProcessingModeLinear &&
                _colorProcessingMode != MTLFXSpatialScalerColorProcessingModePerceptual) ||
               (_colorTextureFormat != MTLPixelFormatRGBA8Unorm && _colorTextureFormat != MTLPixelFormatBGRA8Unorm) ||
               (_outputTextureFormat != MTLPixelFormatRGBA8Unorm && _outputTextureFormat != MTLPixelFormatBGRA8Unorm)) {
        return nil;
    }
    return [[MineMTLFXSpatialScaler alloc] initWithDevice:device descriptor:self];
}
@end

@interface MineMTLFXTemporalScaler : NSObject <MTLFXTemporalScaler> {
    id<MTLDevice> _device;
    id _context;
    MTLTexture *_colorTexture, *_depthTexture, *_motionTexture, *_outputTexture, *_exposureTexture, *_reactiveMaskTexture;
    id<MTLFence> _fence;
    MTLPixelFormat _colorTextureFormat, _depthTextureFormat, _motionTextureFormat, _outputTextureFormat;
    NSUInteger _inputWidth, _inputHeight, _outputWidth, _outputHeight;
    NSUInteger _inputContentWidth, _inputContentHeight;
    float _preExposure, _jitterOffsetX, _jitterOffsetY, _motionVectorScaleX, _motionVectorScaleY;
    float _inputContentMinScale, _inputContentMaxScale;
    BOOL _reset, _depthReversed, _dynamicContent;
}
- (instancetype)initWithDevice:(id<MTLDevice>)device descriptor:(MTLFXTemporalScalerDescriptor *)descriptor;
@end

@implementation MineMTLFXTemporalScaler
@synthesize colorTexture = _colorTexture, depthTexture = _depthTexture, motionTexture = _motionTexture,
            outputTexture = _outputTexture, exposureTexture = _exposureTexture,
            reactiveMaskTexture = _reactiveMaskTexture, fence = _fence,
            colorTextureFormat = _colorTextureFormat, depthTextureFormat = _depthTextureFormat,
            motionTextureFormat = _motionTextureFormat, outputTextureFormat = _outputTextureFormat,
            inputWidth = _inputWidth, inputHeight = _inputHeight,
            outputWidth = _outputWidth, outputHeight = _outputHeight,
            inputContentWidth = _inputContentWidth, inputContentHeight = _inputContentHeight,
            preExposure = _preExposure, jitterOffsetX = _jitterOffsetX, jitterOffsetY = _jitterOffsetY,
            motionVectorScaleX = _motionVectorScaleX, motionVectorScaleY = _motionVectorScaleY,
            inputContentMinScale = _inputContentMinScale, inputContentMaxScale = _inputContentMaxScale,
            reset = _reset, depthReversed = _depthReversed;

- (instancetype)initWithDevice:(id<MTLDevice>)device descriptor:(MTLFXTemporalScalerDescriptor *)descriptor {
    if ((self = [super init])) {
        _device = [device retain];
        _colorTextureFormat = descriptor.colorTextureFormat;
        _depthTextureFormat = descriptor.depthTextureFormat;
        _motionTextureFormat = descriptor.motionTextureFormat;
        _outputTextureFormat = descriptor.outputTextureFormat;
        _inputWidth = descriptor.inputWidth;
        _inputHeight = descriptor.inputHeight;
        _outputWidth = descriptor.outputWidth;
        _outputHeight = descriptor.outputHeight;
        _inputContentWidth = descriptor.inputWidth;
        _inputContentHeight = descriptor.inputHeight;
        _dynamicContent = descriptor.isInputContentPropertiesEnabled;
        _inputContentMinScale = descriptor.inputContentMinScale > 0.0f ? descriptor.inputContentMinScale : 1.0f;
        _inputContentMaxScale = descriptor.inputContentMaxScale > 0.0f ? descriptor.inputContentMaxScale : 3.0f;
        _preExposure = 1.0f;
        _motionVectorScaleX = 1.0f;
        _motionVectorScaleY = 1.0f;
        const mine_metal_temporal_descriptor configuration={
            (uint32_t)_inputWidth,(uint32_t)_inputHeight,(uint32_t)_outputWidth,(uint32_t)_outputHeight,
            (uint32_t)_colorTextureFormat,(uint32_t)_depthTextureFormat,
            (uint32_t)_motionTextureFormat,(uint32_t)_outputTextureFormat};
        _context = [(id<MineMetalFXDevice>)device mineNewTemporalContext:&configuration];
        if (!_context) {
            [self release];
            return nil;
        }
    }
    return self;
}

- (MTLTextureUsage)colorTextureUsage { return MTLTextureUsageShaderRead; }
- (MTLTextureUsage)depthTextureUsage { return MTLTextureUsageShaderRead; }
- (MTLTextureUsage)motionTextureUsage { return MTLTextureUsageShaderRead; }
- (MTLTextureUsage)outputTextureUsage { return MTLTextureUsageRenderTarget; }

- (BOOL)mineValidInput:(MTLTexture *)texture format:(MTLPixelFormat)format {
    return texture.device==_device && texture.width==_inputWidth && texture.height==_inputHeight &&
           texture.pixelFormat==format && (texture.usage&MTLTextureUsageShaderRead);
}

- (void)encodeToCommandBuffer:(MTLCommandBuffer *)commandBuffer {
    const double scaleX=(double)_outputWidth/_inputContentWidth;
    const double scaleY=(double)_outputHeight/_inputContentHeight;
    const BOOL validContent=_inputContentWidth && _inputContentHeight &&
        _inputContentWidth<=_inputWidth && _inputContentHeight<=_inputHeight &&
        (_dynamicContent ? (scaleX>=_inputContentMinScale && scaleY>=_inputContentMinScale &&
                            scaleX<=_inputContentMaxScale && scaleY<=_inputContentMaxScale) :
                           (_inputContentWidth==_inputWidth && _inputContentHeight==_inputHeight));
    if (commandBuffer.device!=_device || !validContent ||
        ![self mineValidInput:_colorTexture format:_colorTextureFormat] ||
        ![self mineValidInput:_depthTexture format:_depthTextureFormat] ||
        ![self mineValidInput:_motionTexture format:_motionTextureFormat] ||
        _outputTexture.device!=_device || _outputTexture.pixelFormat!=_outputTextureFormat ||
        _outputTexture.width!=_outputWidth || _outputTexture.height!=_outputHeight ||
        !(_outputTexture.usage & self.outputTextureUsage) ||
        _reactiveMaskTexture || _fence) {
        [NSException raise:NSInvalidArgumentException format:@"Invalid or unsupported MetalFX temporal textures, device, fence, or content extent"];
        return;
    }
    const mine_metal_temporal_parameters parameters={(uint32_t)_inputContentWidth,(uint32_t)_inputContentHeight,
        _reset!=NO,_depthReversed!=NO,_jitterOffsetX,_jitterOffsetY,_motionVectorScaleX,_motionVectorScaleY,_preExposure};
    if (![commandBuffer mineEncodeTemporalContext:_context color:_colorTexture depth:_depthTexture
            motion:_motionTexture output:_outputTexture exposure:_exposureTexture parameters:&parameters])
        [NSException raise:NSInvalidArgumentException format:@"MetalFX temporal scaling could not be encoded"];
}

- (void)dealloc {
    [_context release];
    [_device release];
    [_colorTexture release];
    [_depthTexture release];
    [_motionTexture release];
    [_outputTexture release];
    [_exposureTexture release];
    [_reactiveMaskTexture release];
    [_fence release];
    [super dealloc];
}
@end

@implementation MTLFXTemporalScalerDescriptor
@synthesize colorTextureFormat = _colorTextureFormat, depthTextureFormat = _depthTextureFormat,
            motionTextureFormat = _motionTextureFormat, outputTextureFormat = _outputTextureFormat,
            inputWidth = _inputWidth, inputHeight = _inputHeight,
            outputWidth = _outputWidth, outputHeight = _outputHeight,
            autoExposureEnabled = _autoExposureEnabled,
            inputContentPropertiesEnabled = _inputContentPropertiesEnabled,
            inputContentMinScale = _inputContentMinScale, inputContentMaxScale = _inputContentMaxScale,
            reactiveMaskTextureEnabled = _reactiveMaskTextureEnabled,
            reactiveMaskTextureFormat = _reactiveMaskTextureFormat;

+ (BOOL)supportsDevice:(id<MTLDevice>)device {
    return [device respondsToSelector:@selector(mineSupportsTemporalScale)] &&
           [(id<MineMetalFXDevice>)device mineSupportsTemporalScale];
}
+ (float)supportedInputContentMinScaleForDevice:(id<MTLDevice>)device { return [self supportsDevice:device] ? 1.0f : 0.0f; }
+ (float)supportedInputContentMaxScaleForDevice:(id<MTLDevice>)device { return [self supportsDevice:device] ? 3.0f : 0.0f; }

- (id)copyWithZone:(NSZone *)zone {
    MTLFXTemporalScalerDescriptor *copy = [[[self class] allocWithZone:zone] init];
    copy.colorTextureFormat = _colorTextureFormat;
    copy.depthTextureFormat = _depthTextureFormat;
    copy.motionTextureFormat = _motionTextureFormat;
    copy.outputTextureFormat = _outputTextureFormat;
    copy.inputWidth = _inputWidth;
    copy.inputHeight = _inputHeight;
    copy.outputWidth = _outputWidth;
    copy.outputHeight = _outputHeight;
    copy.autoExposureEnabled = _autoExposureEnabled;
    copy.inputContentPropertiesEnabled = _inputContentPropertiesEnabled;
    copy.inputContentMinScale = _inputContentMinScale;
    copy.inputContentMaxScale = _inputContentMaxScale;
    copy.reactiveMaskTextureEnabled = _reactiveMaskTextureEnabled;
    copy.reactiveMaskTextureFormat = _reactiveMaskTextureFormat;
    return copy;
}

- (id<MTLFXTemporalScaler>)newTemporalScalerWithDevice:(id<MTLDevice>)device {
    if (![[self class] supportsDevice:device] || !_inputWidth || !_inputHeight ||
        _inputWidth>_outputWidth || _inputHeight>_outputHeight ||
        _outputWidth>UINT32_MAX || _outputHeight>UINT32_MAX ||
        _colorTextureFormat>UINT32_MAX || _depthTextureFormat>UINT32_MAX ||
        _motionTextureFormat>UINT32_MAX || _outputTextureFormat>UINT32_MAX ||
        _autoExposureEnabled || _reactiveMaskTextureEnabled) return nil;
    const double scaleX=(double)_outputWidth/_inputWidth;
    const double scaleY=(double)_outputHeight/_inputHeight;
    if (scaleX>3.0 || scaleY>3.0) return nil;
    if (_inputContentPropertiesEnabled) {
        const float minimum=_inputContentMinScale==0.0f?1.0f:_inputContentMinScale;
        const float maximum=_inputContentMaxScale==0.0f?3.0f:_inputContentMaxScale;
        if (!(minimum>=1.0f && maximum<=3.0f && minimum<=maximum &&
              minimum<=scaleX && minimum<=scaleY && scaleX<=maximum && scaleY<=maximum)) return nil;
    }
    return [[MineMTLFXTemporalScaler alloc] initWithDevice:device descriptor:self];
}
@end
