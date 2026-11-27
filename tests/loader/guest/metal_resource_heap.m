/* SPDX-License-Identifier: MIT */
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <mine_gfx.h>
#include <stdio.h>
#include <string.h>

@interface NSObject (HeapTestStats)
- (BOOL)mineGetGraphicsStats:(mine_gfx_stats *)stats;
@end

#define CHECK(condition) do { if (!(condition)) { \
    fprintf(stderr,"Metal heap failure at line %d: %s\n",__LINE__,#condition); return NO; \
} } while (0)

static id<MTLHeap> heapFor(id<MTLDevice> device, NSUInteger type, NSUInteger storage, NSUInteger bytes) {
    MTLHeapDescriptor *descriptor=[MTLHeapDescriptor new];
    descriptor.type=type;
    descriptor.size=bytes;
    descriptor.storageMode=storage;
    id<MTLHeap> heap=[device newHeapWithDescriptor:descriptor];
    [descriptor release];
    return heap;
}

static void encodeCopy(MTLCommandBuffer *command, MTLBuffer *source, MTLBuffer *destination, NSUInteger bytes) {
    id<MTLBlitCommandEncoder> encoder=[command blitCommandEncoder];
    [encoder copyFromBuffer:source sourceOffset:0 toBuffer:destination destinationOffset:0 size:bytes];
    [encoder endEncoding];
}

static BOOL placementBuffers(id<MTLDevice> device, id<MTLCommandQueue> queue) {
    const NSUInteger bytes=256;
    MTLSizeAndAlign requirements=[device heapBufferSizeAndAlignWithLength:bytes options:MTLResourceStorageModeShared];
    CHECK(requirements.size>=bytes && requirements.align);
    NSUInteger offset=requirements.align;
    const NSUInteger allocation=8*(requirements.align+requirements.size);
    MTLBuffer *input=[device newBufferWithLength:bytes options:MTLResourceStorageModeShared];
    MTLBuffer *output=[device newBufferWithLength:bytes options:MTLResourceStorageModeShared];
    CHECK(input.contents && output.contents);
    memset(input.contents,0x7b,bytes);
    NSUInteger before=device.currentAllocatedSize;
    id<MTLHeap> heap=heapFor(device,MTLHeapTypePlacement,MTLStorageModeShared,allocation);
    CHECK(heap && heap.currentAllocatedSize==allocation && heap.usedSize==0);
    CHECK(device.currentAllocatedSize-before==allocation);
    CHECK(![heap newBufferWithLength:bytes options:MTLResourceStorageModeShared] &&
          ![heap newBufferWithLength:bytes options:MTLResourceStorageModeShared offset:1] &&
          ![heap newBufferWithLength:bytes options:MTLResourceStorageModeShared offset:allocation]);
    MTLBuffer *first=[heap newBufferWithLength:bytes options:MTLResourceStorageModeShared offset:offset];
    MTLBuffer *alias=[heap newBufferWithLength:bytes options:MTLResourceStorageModeShared offset:offset];
    MTLSizeAndAlign spanRequirements=[device heapBufferSizeAndAlignWithLength:offset+bytes options:MTLResourceStorageModeShared];
    MTLBuffer *span=[heap newBufferWithLength:offset+bytes options:MTLResourceStorageModeShared offset:0];
    CHECK(first && alias && span && first.heap==heap && first.heapOffset==offset);
    CHECK(span.contents && first.contents==alias.contents && (char *)span.contents+offset==first.contents);
    CHECK(first.hazardTrackingMode==MTLHazardTrackingModeUntracked);
    CHECK(heap.usedSize==2*requirements.size+spanRequirements.size &&
          device.currentAllocatedSize==before+allocation);
    [first makeAliasable];
    CHECK(!first.isAliasable);
    [span release];

    @autoreleasepool {
        MTLCommandBuffer *command=[queue commandBuffer];
        encodeCopy(command,input,first,bytes);
        encodeCopy(command,alias,output,bytes);
        [command commit];
        [command waitUntilCompleted];
        CHECK(command.status==MTLCommandBufferStatusCompleted && !memcmp(output.contents,input.contents,bytes));
    }
    [first release];
    CHECK(!memcmp(alias.contents,input.contents,bytes));
    [alias release];
    [heap release];
    [input release];
    [output release];
    puts("placed buffers share GPU writes and mapped addresses");
    return YES;
}

static BOOL automaticBuffers(id<MTLDevice> device, id<MTLCommandQueue> queue) {
    const NSUInteger bytes=256, options=MTLResourceStorageModePrivate;
    MTLSizeAndAlign requirements=[device heapBufferSizeAndAlignWithLength:bytes options:options];
    CHECK(requirements.size>=bytes && requirements.align);
    id<MTLHeap> heap=heapFor(device,MTLHeapTypeAutomatic,MTLStorageModePrivate,requirements.size);
    CHECK(heap && [heap maxAvailableSizeWithAlignment:requirements.align]==requirements.size);
    MTLBuffer *old=[heap newBufferWithLength:bytes options:options];
    MTLBuffer *input=[device newBufferWithLength:bytes options:MTLResourceStorageModeShared];
    MTLBuffer *output=[device newBufferWithLength:bytes options:MTLResourceStorageModeShared];
    id<MTLEvent> event=[device newEvent];
    CHECK(old && input.contents && output.contents && event && !old.contents);
    CHECK(old.heap==heap && old.heapOffset==0 && heap.usedSize==requirements.size);
    CHECK(![heap newBufferWithLength:bytes options:options] &&
          ![heap newBufferWithLength:bytes options:options offset:0]);
    memset(input.contents,0x5a,bytes);
    @autoreleasepool {
        MTLCommandBuffer *produce=[queue commandBuffer];
        encodeCopy(produce,input,old,bytes);
        [produce encodeSignalEvent:event value:1];
        [produce commit];
        [old makeAliasable];
        [old makeAliasable];
        CHECK(old.isAliasable && heap.usedSize==0 &&
              [heap maxAvailableSizeWithAlignment:requirements.align]==requirements.size);
        MTLBuffer *reused=[heap newBufferWithLength:bytes options:options];
        CHECK(reused && reused.heapOffset==old.heapOffset && !reused.isAliasable);
        MTLCommandBuffer *consume=[queue commandBuffer];
        [consume encodeWaitForEvent:event value:1];
        encodeCopy(consume,reused,output,bytes);
        [consume commit];
        [consume waitUntilCompleted];
        [produce waitUntilCompleted];
        CHECK(produce.status==MTLCommandBufferStatusCompleted && consume.status==MTLCommandBufferStatusCompleted);
        CHECK(!memcmp(input.contents,output.contents,bytes));
        [reused release];
    }
    [old release];
    [event release];
    [heap release];
    [input release];
    [output release];

    id<MTLHeap> bulk=heapFor(device,MTLHeapTypeAutomatic,MTLStorageModePrivate,2*requirements.align+requirements.size);
    CHECK(bulk);
    for(unsigned i=0;i<128;++i) {
        MTLBuffer *buffer=[bulk newBufferWithLength:bytes options:options];
        CHECK(buffer && buffer.heapOffset==0);
        [buffer release];
        CHECK(bulk.usedSize==0 && [bulk maxAvailableSizeWithAlignment:requirements.align]==bulk.size);
    }
    [bulk release];
    puts("automatic ranges reused after makeAliasable and normal destruction");
    return YES;
}

static BOOL placementTextures(id<MTLDevice> device, id<MTLCommandQueue> queue) {
    MTLTextureDescriptor *desc=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm
                                                                               width:8 height:8 mipmapped:YES];
    desc.storageMode=MTLStorageModePrivate;
    desc.usage=MTLTextureUsageShaderRead;
    MTLSizeAndAlign size=[device heapTextureSizeAndAlignWithDescriptor:desc];
    CHECK(size.size>=256 && size.align);
    MTLBuffer *input=[device newBufferWithLength:2048 options:MTLResourceStorageModeShared];
    MTLBuffer *output=[device newBufferWithLength:2048 options:MTLResourceStorageModeShared];
    CHECK(input.contents && output.contents);
    void *pixels=input.contents;
    id<MTLHeap> heap=heapFor(device,MTLHeapTypePlacement,MTLStorageModePrivate,size.size);
    CHECK(heap && heap.currentAllocatedSize==size.size);
    MTLTexture *first=[heap newTextureWithDescriptor:desc offset:0];
    MTLTexture *second=[heap newTextureWithDescriptor:desc offset:0];
    CHECK(first && second && first.heap==heap && second.heapOffset==0 &&
          second.mipmapLevelCount==desc.mipmapLevelCount && heap.usedSize==2*size.size);
    CHECK(heap.currentAllocatedSize==size.size && ![heap newTextureWithDescriptor:desc offset:1]);
    MTLTexture *textures[]={first,second};
    for(unsigned i=0;i<2;++i) {
        @autoreleasepool {
            MTLTexture *texture=textures[i];
            memset(pixels,0x19+i*0x61,2048);
            MTLCommandBuffer *command=[queue commandBuffer];
            id<MTLBlitCommandEncoder> encoder=[command blitCommandEncoder];
            [encoder copyFromBuffer:input sourceOffset:0 sourceBytesPerRow:256 sourceBytesPerImage:2048
                sourceSize:MTLSizeMake(8,8,1) toTexture:texture destinationSlice:0 destinationLevel:0
                destinationOrigin:MTLOriginMake(0,0,0)];
            [encoder copyFromTexture:texture sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0)
                sourceSize:MTLSizeMake(8,8,1) toBuffer:output destinationOffset:0 destinationBytesPerRow:256
                destinationBytesPerImage:2048];
            [encoder endEncoding];
            [command commit];
            [command waitUntilCompleted];
            CHECK(command.status==MTLCommandBufferStatusCompleted);
            for(NSUInteger row=0;row<8;++row)
                CHECK(!memcmp((const char *)output.contents+row*256,(const char *)pixels+row*256,32));
        }
    }
    [first release];
    [second release];
    [heap release];
    [input release];
    [output release];
    id<MTLHeap> reusable=heapFor(device,MTLHeapTypeAutomatic,MTLStorageModePrivate,size.size);
    MTLTexture *temporary=[reusable newTextureWithDescriptor:desc];
    CHECK(temporary && reusable.usedSize==size.size);
    [temporary makeAliasable];
    CHECK(temporary.isAliasable && reusable.usedSize==0);
    MTLBuffer *buffer=[reusable newBufferWithLength:256 options:MTLResourceStorageModePrivate];
    CHECK(buffer && buffer.heapOffset==temporary.heapOffset);
    [buffer release];
    [temporary release];
    [reusable release];
    puts("placed mip textures share one device allocation and transfer verified pixels");
    return YES;
}

static BOOL attachments(id<MTLDevice> device, id<MTLCommandQueue> queue) {
    const NSUInteger samples=[device supportsTextureSampleCount:4]?4:1;
    MTLTextureDescriptor *desc=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm
                                                                               width:8 height:8 mipmapped:NO];
    desc.storageMode=MTLStorageModePrivate;
    desc.usage=MTLTextureUsageRenderTarget;
    MTLTexture *resolve=samples>1?[device newTextureWithDescriptor:desc]:nil;
    CHECK(samples==1||resolve);
    if(samples>1)desc.textureType=MTLTextureType2DMultisample;
    desc.sampleCount=samples;
    MTLTextureDescriptor *depthDesc=[desc copy];
    depthDesc.pixelFormat=MTLPixelFormatDepth32Float;
    MTLSizeAndAlign color=[device heapTextureSizeAndAlignWithDescriptor:desc];
    MTLSizeAndAlign depth=[device heapTextureSizeAndAlignWithDescriptor:depthDesc];
    CHECK(color.size && color.align && depth.size && depth.align);
    NSUInteger depthOffset=(color.size+depth.align-1)&~(depth.align-1);
    id<MTLHeap> heap=heapFor(device,MTLHeapTypePlacement,MTLStorageModePrivate,depthOffset+depth.size);
    MTLTexture *colorAttachment=[heap newTextureWithDescriptor:desc offset:0];
    MTLTexture *depthAttachment=[heap newTextureWithDescriptor:depthDesc offset:depthOffset];
    [depthDesc release];
    CHECK(colorAttachment && depthAttachment && depthAttachment.heapOffset==depthOffset);
    void *pixels;
    MTLBuffer *output=[device newBufferWithLength:2048 options:MTLResourceStorageModeShared];
    CHECK((pixels=output.contents));
    @autoreleasepool {
        MTLCommandBuffer *command=[queue commandBuffer];
        MTLRenderPassDescriptor *pass=[MTLRenderPassDescriptor renderPassDescriptor];
        pass.colorAttachments[0].texture=colorAttachment;
        pass.colorAttachments[0].resolveTexture=resolve;
        pass.colorAttachments[0].loadAction=MTLLoadActionClear;
        pass.colorAttachments[0].storeAction=resolve?MTLStoreActionMultisampleResolve:MTLStoreActionStore;
        pass.colorAttachments[0].clearColor=MTLClearColorMake(0,1,0,1);
        pass.depthAttachment.texture=depthAttachment;
        pass.depthAttachment.loadAction=MTLLoadActionClear;
        pass.depthAttachment.storeAction=MTLStoreActionDontCare;
        pass.depthAttachment.clearDepth=0.75;
        MTLRenderCommandEncoder *render=[command renderCommandEncoderWithDescriptor:pass];
        CHECK(render);
        [render endEncoding];
        id<MTLBlitCommandEncoder> encoder=[command blitCommandEncoder];
        [encoder copyFromTexture:(resolve?:colorAttachment) sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0)
            sourceSize:MTLSizeMake(8,8,1) toBuffer:output destinationOffset:0 destinationBytesPerRow:256
            destinationBytesPerImage:2048];
        [encoder endEncoding];
        [command commit];
        [command waitUntilCompleted];
        CHECK(command.status==MTLCommandBufferStatusCompleted);
        for(NSUInteger row=0;row<8;++row)
            for(NSUInteger col=0;col<8;++col)
                CHECK(!memcmp((char *)pixels+row*256+col*4,(uint8_t[]){0,255,0,255},4));
    }
    [output release];
    [resolve release];
    [colorAttachment release];
    [depthAttachment release];
    [heap release];
    printf("heap render and depth attachments verified at %lu samples\n",(unsigned long)samples);
    return YES;
}

int main(void) {
    @autoreleasepool {
        id<MTLDevice> device=MTLCreateSystemDefaultDevice();
        if(!device)return 77;
        id<MTLCommandQueue> queue=[device newCommandQueue];
        if(!queue || !placementBuffers(device,queue) || !automaticBuffers(device,queue) ||
           !placementTextures(device,queue) || !attachments(device,queue))return 1;
        mine_gfx_stats stats={0};
        BOOL clean=[(id)device mineGetGraphicsStats:&stats] && stats.validation_errors==0;
        [queue release];
        return clean?0:1;
    }
}
