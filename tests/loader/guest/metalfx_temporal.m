/* SPDX-License-Identifier: MIT -- pixel tests for the public temporal scaler. */
#import <MetalFX/MetalFX.h>
#include <stdint.h>
#include <stdio.h>
#include <time.h>

enum { Width=4, Height=2, OutputWidth=8, OutputHeight=4 };

static MTLTexture *texture(id<MTLDevice> device,MTLPixelFormat format,NSUInteger width,NSUInteger height,
    MTLTextureUsage usage,MTLStorageMode storage) {
    MTLTextureDescriptor *desc=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:format
        width:width height:height mipmapped:NO];
    desc.usage=usage;
    desc.storageMode=storage;
    return [[device newTextureWithDescriptor:desc] autorelease];
}

static MTLFXTemporalScalerDescriptor *descriptor(MTLPixelFormat depth,MTLPixelFormat motion,
    NSUInteger width,NSUInteger height) {
    MTLFXTemporalScalerDescriptor *desc=[[[MTLFXTemporalScalerDescriptor alloc] init] autorelease];
    desc.colorTextureFormat=MTLPixelFormatRGBA8Unorm;
    desc.outputTextureFormat=MTLPixelFormatBGRA8Unorm;
    desc.depthTextureFormat=depth;
    desc.motionTextureFormat=motion;
    desc.inputWidth=width;
    desc.inputHeight=height;
    desc.outputWidth=width*2;
    desc.outputHeight=height*2;
    return desc;
}

static id<MTLFXTemporalScaler> configured(id<MTLDevice> device,BOOL renderPlanes,BOOL dynamic) {
    MTLFXTemporalScalerDescriptor *desc=descriptor(renderPlanes?MTLPixelFormatDepth32Float:MTLPixelFormatR32Float,
        renderPlanes?MTLPixelFormatRG16Float:MTLPixelFormatRG32Float,Width,Height);
    desc.inputContentPropertiesEnabled=dynamic;
    id<MTLFXTemporalScaler> scaler=[[desc newTemporalScalerWithDevice:device] autorelease];
    if (!scaler) return nil;
    const MTLTextureUsage render=renderPlanes?MTLTextureUsageRenderTarget:0;
    const MTLStorageMode storage=renderPlanes?MTLStorageModePrivate:MTLStorageModeShared;
    scaler.colorTexture=texture(device,desc.colorTextureFormat,Width,Height,scaler.colorTextureUsage,MTLStorageModeShared);
    scaler.depthTexture=texture(device,desc.depthTextureFormat,Width,Height,scaler.depthTextureUsage|render,storage);
    scaler.motionTexture=texture(device,desc.motionTextureFormat,Width,Height,scaler.motionTextureUsage|render,storage);
    scaler.outputTexture=texture(device,desc.outputTextureFormat,OutputWidth,OutputHeight,
                                  scaler.outputTextureUsage,MTLStorageModePrivate);
    return scaler.colorTexture&&scaler.depthTexture&&scaler.motionTexture&&scaler.outputTexture?scaler:nil;
}

static const uint8_t edge[]={51,51,204,204}, flat[]={128,128,128,128}, padded[]={51,51,204,0};
static void colors(id<MTLFXTemporalScaler> scaler,const uint8_t red[Width]) {
    uint8_t input[Height][Width][4];
    for (size_t y=0;y<Height;++y) for (size_t x=0;x<Width;++x) {
        input[y][x][0]=red[x];
        input[y][x][1]=32;
        input[y][x][2]=64;
        input[y][x][3]=255;
    }
    [scaler.colorTexture replaceRegion:MTLRegionMake2D(0,0,Width,Height) mipmapLevel:0
                            withBytes:input bytesPerRow:sizeof(input[0])];
}

static void uploadPlanes(id<MTLFXTemporalScaler> scaler,float d,float vector) {
    float depth[Height][Width];
    float motion[Height][Width][2];
    for (size_t y=0;y<Height;++y) for (size_t x=0;x<Width;++x) {
        depth[y][x]=d;
        motion[y][x][0]=vector;
        motion[y][x][1]=0;
    }
    const MTLRegion region=MTLRegionMake2D(0,0,Width,Height);
    [scaler.depthTexture replaceRegion:region mipmapLevel:0 withBytes:depth bytesPerRow:sizeof(depth[0])];
    [scaler.motionTexture replaceRegion:region mipmapLevel:0 withBytes:motion bytesPerRow:sizeof(motion[0])];
}

static BOOL renderPlanes(id<MTLFXTemporalScaler> scaler,MTLCommandBuffer *command,float d,float vector) {
    MTLRenderPassDescriptor *pass=[MTLRenderPassDescriptor renderPassDescriptor];
    pass.depthAttachment.texture=scaler.depthTexture;
    pass.depthAttachment.loadAction=MTLLoadActionClear;
    pass.depthAttachment.storeAction=MTLStoreActionStore;
    pass.depthAttachment.clearDepth=d;
    MTLRenderCommandEncoder *encoder=[command renderCommandEncoderWithDescriptor:pass];
    if (!encoder) return NO;
    [encoder endEncoding];
    pass=[MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture=scaler.motionTexture;
    pass.colorAttachments[0].loadAction=MTLLoadActionClear;
    pass.colorAttachments[0].storeAction=MTLStoreActionStore;
    pass.colorAttachments[0].clearColor=MTLClearColorMake(vector,0,0,1);
    encoder=[command renderCommandEncoderWithDescriptor:pass];
    if (!encoder) return NO;
    [encoder endEncoding];
    return YES;
}

static BOOL sample(id<MTLFXTemporalScaler> scaler,MTLCommandBuffer *command,MTLBuffer *readback) {
    [scaler encodeToCommandBuffer:command];
    id<MTLBlitCommandEncoder> blit=[command blitCommandEncoder];
    if (!blit) return NO;
    [blit copyFromTexture:scaler.outputTexture sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0)
               sourceSize:MTLSizeMake(OutputWidth,OutputHeight,1) toBuffer:readback destinationOffset:0
               destinationBytesPerRow:256 destinationBytesPerImage:0];
    [blit endEncoding];
    [command commit];
    [command waitUntilCompleted];
    if (command.error) fprintf(stderr,"MetalFX temporal command: %s\n",command.error.localizedDescription.UTF8String);
    return command.status==MTLCommandBufferStatusCompleted;
}

static BOOL checkRed(MTLBuffer *readback,unsigned x,int expected,const char *caseName) {
    const uint8_t *pixel=(const uint8_t *)readback.contents+256+x*4;
    const int actual=pixel[2];
    if (actual>=expected-2 && actual<=expected+2 && pixel[3]==255) return YES;
    fprintf(stderr,"MetalFX %s red %d expected %d, alpha %u\n",caseName,actual,expected,pixel[3]);
    return NO;
}

static BOOL checkSequences(id<MTLDevice> device,id<MTLCommandQueue> queue,MTLBuffer *readback) {
    id<MTLFXTemporalScaler> scaler=configured(device,NO,YES);
    if (!scaler) return NO;
    colors(scaler,edge);
    uploadPlanes(scaler,0.5,0);
    if (!sample(scaler,[queue commandBuffer],readback) || !checkRed(readback,5,204,"initial frame")) return NO;

    colors(scaler,flat);
    @autoreleasepool {
        scaler.reset=YES;
        // Dropping a recorded reset must leave the submitted frame's history intact.
        [scaler encodeToCommandBuffer:[queue commandBuffer]];
    }
    scaler.reset=NO;
    if (!sample(scaler,[queue commandBuffer],readback) || !checkRed(readback,5,138,"color history")) return NO;

    scaler.reset=YES;
    colors(scaler,edge);
    if (!sample(scaler,[queue commandBuffer],readback)) return NO;
    scaler.reset=NO;
    colors(scaler,flat);
    uploadPlanes(scaler,0.5,-1);
    scaler.motionVectorScaleX=2;
    if (!sample(scaler,[queue commandBuffer],readback) || !checkRed(readback,5,118,"backward motion")) return NO;

    scaler.reset=YES;
    colors(scaler,edge);
    if (!sample(scaler,[queue commandBuffer],readback)) return NO;
    scaler.reset=NO;
    colors(scaler,flat);
    uploadPlanes(scaler,0.8,0);
    if (!sample(scaler,[queue commandBuffer],readback) || !checkRed(readback,5,128,"depth disocclusion")) return NO;

    colors(scaler,edge);
    scaler.reset=YES;
    if (!sample(scaler,[queue commandBuffer],readback) || !checkRed(readback,3,89,"zero jitter")) return NO;
    scaler.jitterOffsetX=0.5;
    if (!sample(scaler,[queue commandBuffer],readback) || !checkRed(readback,3,51,"jitter")) return NO;

    scaler.jitterOffsetX=0;
    scaler.inputContentWidth=3;
    colors(scaler,padded);
    if (!sample(scaler,[queue commandBuffer],readback) || !checkRed(readback,7,204,"dynamic crop")) return NO;
    scaler.inputContentWidth=2;
    @try {
        [scaler encodeToCommandBuffer:[queue commandBuffer]];
    } @catch (NSException *error) {
        return [error.name isEqualToString:NSInvalidArgumentException];
    }
    return NO;
}

static BOOL checkRenderedPlanes(id<MTLDevice> device,id<MTLCommandQueue> queue,MTLBuffer *readback) {
    id<MTLFXTemporalScaler> scaler=configured(device,YES,NO);
    if (!scaler) return NO;
    scaler.depthReversed=YES;
    colors(scaler,edge);
    MTLCommandBuffer *command=[queue commandBuffer];
    if (!renderPlanes(scaler,command,0.25,0) || !sample(scaler,command,readback) ||
        !checkRed(readback,5,204,"GPU seed")) return NO;
    colors(scaler,flat);
    command=[queue commandBuffer];
    if (!renderPlanes(scaler,command,0.25,-2) || !sample(scaler,command,readback) ||
        !checkRed(readback,5,118,"GPU depth and half motion")) return NO;

    scaler.reset=YES;
    command=[queue commandBuffer];
    if (!renderPlanes(scaler,command,0.25,0) || !sample(scaler,command,readback) ||
        !checkRed(readback,5,128,"explicit reset")) return NO;
    scaler.exposureTexture=texture(device,MTLPixelFormatR32Float,1,1,MTLTextureUsageShaderRead,MTLStorageModeShared);
    if (!scaler.exposureTexture) return NO;
    const float exposure=2;
    [scaler.exposureTexture replaceRegion:MTLRegionMake2D(0,0,1,1) mipmapLevel:0 withBytes:&exposure bytesPerRow:sizeof(exposure)];
    scaler.preExposure=4;
    return sample(scaler,[queue commandBuffer],readback) && checkRed(readback,5,64,"manual and pre-exposure");
}

int main(void) {
    @autoreleasepool {
        id<MTLDevice> device=[MTLCreateSystemDefaultDevice() autorelease];
        if (!device || ![MTLFXTemporalScalerDescriptor supportsDevice:device]) return 77;
        id<MTLCommandQueue> queue=[[device newCommandQueue] autorelease];
        MTLBuffer *readback=[[device newBufferWithLength:OutputHeight*256 options:MTLResourceStorageModeShared] autorelease];
        if (!queue || !readback.contents) return 1;
        const uint64_t start=clock_gettime_nsec_np(CLOCK_MONOTONIC);
        const BOOL uploads=checkSequences(device,queue,readback);
        const BOOL rendered=checkRenderedPlanes(device,queue,readback);
        printf("MetalFX temporal %s, uploaded=%d rendered=%d, wall_ns=%llu\n",device.name.UTF8String,
               uploads,rendered,(unsigned long long)(clock_gettime_nsec_np(CLOCK_MONOTONIC)-start));
        return uploads&&rendered?0:1;
    }
}
