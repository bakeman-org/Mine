/* SPDX-License-Identifier: MIT -- public MetalFX pixel and GPU ordering probe. */
#import <MetalFX/MetalFX.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

static MTLTexture *newTexture(id<MTLDevice> device, MTLPixelFormat format, NSUInteger size,
                              MTLTextureUsage usage, MTLStorageMode storage) {
    MTLTextureDescriptor *desc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:format
        width:size height:size mipmapped:NO];
    desc.storageMode = storage;
    desc.usage = usage;
    return [device newTextureWithDescriptor:desc];
}

static BOOL encodeAndCopy(id<MTLFXSpatialScaler> scaler, MTLCommandBuffer *command, MTLBuffer *readback) {
    [scaler encodeToCommandBuffer:command];
    id<MTLBlitCommandEncoder> blit = [command blitCommandEncoder];
    if (!blit) return NO;
    [blit copyFromTexture:scaler.outputTexture sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0)
                sourceSize:MTLSizeMake(scaler.outputWidth,scaler.outputHeight,1)
                    toBuffer:readback destinationOffset:0 destinationBytesPerRow:256 destinationBytesPerImage:0];
    [blit endEncoding];
    [command commit];
    [command waitUntilCompleted];
    if (command.error) fprintf(stderr,"MetalFX command: %s\n",command.error.localizedDescription.UTF8String);
    return command.status == MTLCommandBufferStatusCompleted;
}

static BOOL checkContentRegion(id<MTLDevice> device, id<MTLCommandQueue> queue, MTLBuffer *readback) {
    MTLFXSpatialScalerDescriptor *desc = [[MTLFXSpatialScalerDescriptor alloc] init];
    desc.colorTextureFormat = MTLPixelFormatRGBA8Unorm;
    desc.outputTextureFormat = MTLPixelFormatBGRA8Unorm;
    desc.colorProcessingMode = MTLFXSpatialScalerColorProcessingModePerceptual;
    desc.inputWidth = desc.inputHeight = 4;
    desc.outputWidth = desc.outputHeight = 8;
    id<MTLFXSpatialScaler> scaler = [[desc newSpatialScalerWithDevice:device] autorelease];
    [desc release];
    if (!scaler) return NO;
    scaler.colorTexture = [newTexture(device,scaler.colorTextureFormat,4,scaler.colorTextureUsage,MTLStorageModeShared) autorelease];
    scaler.outputTexture = [newTexture(device,scaler.outputTextureFormat,8,scaler.outputTextureUsage,MTLStorageModePrivate) autorelease];
    if (!scaler.colorTexture || !scaler.outputTexture) return NO;
    uint8_t source[4][4][4];
    for (size_t y=0;y<4;++y) for (size_t x=0;x<4;++x) {
        const uint8_t *pixel = (x<2 && y<2) ? (uint8_t[]){221,37,15,255} : (uint8_t[]){5,13,241,255};
        memcpy(source[y][x],pixel,4);
    }
    [scaler.colorTexture replaceRegion:MTLRegionMake2D(0,0,4,4) mipmapLevel:0 withBytes:source bytesPerRow:16];
    scaler.inputContentWidth = scaler.inputContentHeight = 2;
    if (!encodeAndCopy(scaler,[queue commandBuffer],readback)) return NO;
    const uint8_t *pixels = readback.contents;
    for (size_t y=0;y<8;++y) for (size_t x=0;x<8;++x)
        if (memcmp(pixels+y*256+x*4,(uint8_t[]){15,37,221,255},4)) return NO;

    scaler.inputContentWidth = scaler.inputContentHeight = 4;
    if (!encodeAndCopy(scaler,[queue commandBuffer],readback) || pixels[7*256+7*4] < 210) return NO;
    scaler.inputContentWidth = 5;
    @try {
        [scaler encodeToCommandBuffer:[queue commandBuffer]];
    } @catch (NSException *exception) {
        return [exception.name isEqualToString:NSInvalidArgumentException];
    }
    return NO;
}

static BOOL checkHDR(id<MTLDevice> device, id<MTLCommandQueue> queue, MTLBuffer *readback) {
    MTLFXSpatialScalerDescriptor *desc = [[MTLFXSpatialScalerDescriptor alloc] init];
    desc.colorTextureFormat = desc.outputTextureFormat = MTLPixelFormatRGBA16Float;
    desc.colorProcessingMode = MTLFXSpatialScalerColorProcessingModeHDR;
    desc.inputWidth = desc.inputHeight = 2;
    desc.outputWidth = desc.outputHeight = 4;
    id<MTLFXSpatialScaler> scaler = [[desc newSpatialScalerWithDevice:device] autorelease];
    [desc release];
    if (!scaler) return NO;
    scaler.colorTexture = [newTexture(device,scaler.colorTextureFormat,2,scaler.colorTextureUsage|MTLTextureUsageRenderTarget,MTLStorageModePrivate) autorelease];
    scaler.outputTexture = [newTexture(device,scaler.outputTextureFormat,4,scaler.outputTextureUsage,MTLStorageModePrivate) autorelease];
    if (!scaler.colorTexture || !scaler.outputTexture) return NO;
    MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture = scaler.colorTexture;
    pass.colorAttachments[0].clearColor = MTLClearColorMake(3.0,0.5,-0.25,1.0);
    pass.colorAttachments[0].loadAction = MTLLoadActionClear;
    pass.colorAttachments[0].storeAction = MTLStoreActionStore;
    MTLCommandBuffer *command = [queue commandBuffer];
    MTLRenderCommandEncoder *encoder = [command renderCommandEncoderWithDescriptor:pass];
    if (!encoder) return NO;
    [encoder endEncoding];
    if (!encodeAndCopy(scaler,command,readback)) return NO;
    const uint8_t *pixels = readback.contents;
    const uint16_t expected[] = {0x4200,0x3800,0xb400,0x3c00};
    for (size_t y=0;y<4;++y) for (size_t x=0;x<4;++x) {
        const uint16_t *actual = (const uint16_t *)(pixels+y*256+x*8);
        // The shader's float32 accumulation can round a constant to an adjacent half.
        for (unsigned channel=0;channel<4;++channel) {
            int difference = (int)actual[channel]-(int)expected[channel];
            if (difference < -1 || difference > 1) {
                fprintf(stderr,"HDR pixel %lu,%lu channel %u got %04x expected %04x\n",
                        x,y,channel,actual[channel],expected[channel]);
                return NO;
            }
        }
    }
    return YES;
}

int main(void) {
    @autoreleasepool {
        id<MTLDevice> device = [MTLCreateSystemDefaultDevice() autorelease];
        if (!device) return 77;
        id<MTLCommandQueue> queue = [[device newCommandQueue] autorelease];
        MTLBuffer *readback = [[device newBufferWithLength:8*256 options:MTLResourceStorageModeShared] autorelease];
        if (!queue || !readback || !readback.contents || ![MTLFXSpatialScalerDescriptor supportsDevice:device]) return 1;
        BOOL region = checkContentRegion(device,queue,readback);
        BOOL hdr = checkHDR(device,queue,readback);
        printf("MetalFX spatial region=%d hdr=%d\n",region,hdr);
        return region && hdr ? 0 : 1;
    }
}
