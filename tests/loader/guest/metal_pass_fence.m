/* SPDX-License-Identifier: MIT */
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <mine_gfx.h>
#include <stdio.h>
#include <string.h>

@interface NSObject (FenceTestStats)
- (BOOL)mineGetGraphicsStats:(mine_gfx_stats *)stats;
@end

#define CHECK(condition) do { if (!(condition)) { \
    fprintf(stderr,"Metal fence failure at line %d: %s\n",__LINE__,#condition); return NO; \
} } while (0)

static id<MTLHeap> privateHeap(id<MTLDevice> device, NSUInteger size) {
    MTLHeapDescriptor *desc=[[[MTLHeapDescriptor alloc] init] autorelease];
    desc.size=size;
    return [[device newHeapWithDescriptor:desc] autorelease];
}

static void copy(id<MTLBlitCommandEncoder> encoder,MTLBuffer *src,MTLBuffer *dst,NSUInteger bytes) {
    [encoder copyFromBuffer:src sourceOffset:0 toBuffer:dst destinationOffset:0 size:bytes];
}

static BOOL mixedPasses(id<MTLDevice> device,id<MTLCommandQueue> queue) {
    const NSUInteger bytes=2048;
    MTLTextureDescriptor *desc=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm
                                                                               width:8 height:8 mipmapped:NO];
    desc.storageMode=MTLStorageModePrivate;
    desc.usage=MTLTextureUsageRenderTarget;
    id<MTLHeap> imageHeap=privateHeap(device,[device heapTextureSizeAndAlignWithDescriptor:desc].size);
    MTLTexture *target=[[imageHeap newTextureWithDescriptor:desc] autorelease];
    id<MTLHeap> bufferHeap=privateHeap(device,[device heapBufferSizeAndAlignWithLength:bytes options:MTLResourceStorageModePrivate].size);
    MTLBuffer *first=[[bufferHeap newBufferWithLength:bytes options:MTLResourceStorageModePrivate] autorelease];
    MTLBuffer *result=[[device newBufferWithLength:bytes options:MTLResourceStorageModeShared] autorelease];
    MTLTextureDescriptor *sampleDesc=[[desc copy] autorelease];
    sampleDesc.usage=MTLTextureUsageShaderRead;
    MTLTexture *sample=[[device newTextureWithDescriptor:sampleDesc] autorelease];
    sampleDesc.usage=MTLTextureUsageShaderWrite;
    MTLTexture *processed=[[device newTextureWithDescriptor:sampleDesc] autorelease];
    id<MTLFence> fence=[device newFence];
    CHECK(target && first && result.contents && sample && processed && fence);
    NSError *error=nil;
    id<MTLLibrary> library=[[device newLibraryWithSource:
        @"#include <metal_stdlib>\n"
         "using namespace metal;\n"
         "kernel void recolor(texture2d<float, access::read> src [[texture(0)]],"
         " texture2d<float, access::write> dst [[texture(1)]], uint2 i [[thread_position_in_grid]])"
         " { float4 c=src.read(i); dst.write(float4(c.g,c.r,c.b,c.a),i); }" options:nil error:&error] autorelease];
    if(!library)fprintf(stderr,"fence MSL: %s\n",error.localizedDescription.UTF8String);
    CHECK(library);
    id<MTLFunction> function=[[library newFunctionWithName:@"recolor"] autorelease];
    id<MTLComputePipelineState> pipeline=[[device newComputePipelineStateWithFunction:function error:&error] autorelease];
    if(!pipeline)fprintf(stderr,"fence shader: %s\n",error.localizedDescription.UTF8String);
    CHECK(pipeline);
    mine_gfx_stats before={0},after={0};
    CHECK([(id)device mineGetGraphicsStats:&before]);
    MTLCommandBuffer *command=[queue commandBuffer];
    MTLRenderPassDescriptor *pass=[MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture=target;
    pass.colorAttachments[0].loadAction=MTLLoadActionClear;
    pass.colorAttachments[0].storeAction=MTLStoreActionStore;
    pass.colorAttachments[0].clearColor=MTLClearColorMake(1,0,0,1);
    MTLRenderCommandEncoder *render=[command renderCommandEncoderWithDescriptor:pass];
    CHECK(render);
    [render updateFence:fence afterStages:MTLRenderStageFragment];
    [render endEncoding];
    id<MTLBlitCommandEncoder> download=[command blitCommandEncoder];
    CHECK(download);
    [download waitForFence:fence];
    [download copyFromTexture:target sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0)
        sourceSize:MTLSizeMake(8,8,1) toBuffer:first destinationOffset:0 destinationBytesPerRow:256 destinationBytesPerImage:bytes];
    [download updateFence:fence];
    [download endEncoding];
    [first makeAliasable];
    MTLBuffer *alias=[[bufferHeap newBufferWithLength:bytes options:MTLResourceStorageModePrivate] autorelease];
    CHECK(first.isAliasable && alias && alias.heapOffset==first.heapOffset);
    id<MTLBlitCommandEncoder> upload=[command blitCommandEncoder];
    [upload waitForFence:fence];
    [upload copyFromBuffer:alias sourceOffset:0 sourceBytesPerRow:256 sourceBytesPerImage:bytes
        sourceSize:MTLSizeMake(8,8,1) toTexture:sample destinationSlice:0 destinationLevel:0
        destinationOrigin:MTLOriginMake(0,0,0)];
    [upload updateFence:fence];
    [upload endEncoding];
    id<MTLComputeCommandEncoder> compute=[command computeCommandEncoder];
    CHECK(compute);
    [compute waitForFence:fence];
    [compute setComputePipelineState:pipeline];
    [compute setTexture:sample atIndex:0];
    [compute setTexture:processed atIndex:1];
    [compute dispatchThreadgroups:MTLSizeMake(8,8,1) threadsPerThreadgroup:MTLSizeMake(1,1,1)];
    [compute updateFence:fence];
    [compute endEncoding];
    // Put a render consumer in this same compound as well to test the
    // vertex-side wait scope and a read/reuse of the fence across encoders.
    pass.colorAttachments[0].loadAction=MTLLoadActionLoad;
    render=[command renderCommandEncoderWithDescriptor:pass];
    CHECK(render);
    [render waitForFence:fence beforeStages:MTLRenderStageVertex];
    [render endEncoding];
    id<MTLBlitCommandEncoder> read=[command blitCommandEncoder];
    [read waitForFence:fence];
    [read copyFromTexture:processed sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0)
        sourceSize:MTLSizeMake(8,8,1) toBuffer:result destinationOffset:0 destinationBytesPerRow:256 destinationBytesPerImage:bytes];
    [read endEncoding];
    [fence release]; // In-flight passes must own the native event generations.
    [command commit];
    [command waitUntilCompleted];
    if(command.error)fprintf(stderr,"fence mixed pass: %s\n",command.error.localizedDescription.UTF8String);
    CHECK(command.status==MTLCommandBufferStatusCompleted);
    const uint8_t *pixels=result.contents;
    for(NSUInteger row=0;row<8;++row)
        for(NSUInteger col=0;col<8;++col)
            CHECK(!memcmp(pixels+row*256+col*4,(uint8_t[]){0,255,0,255},4));
    CHECK([(id)device mineGetGraphicsStats:&after] && after.queue_submits-before.queue_submits==1);
    puts("render, blit and compute chained on heap aliases in one Vulkan submission");
    return YES;
}

static BOOL crossQueues(id<MTLDevice> device,id<MTLCommandQueue> writeQueue,id<MTLCommandQueue> readQueue) {
    const NSUInteger bytes=64;
    id<MTLSharedEvent> gate=[[device newSharedEvent] autorelease];
    id<MTLFence> fence=[[device newFence] autorelease];
    MTLBuffer *src=[[device newBufferWithLength:bytes options:MTLResourceStorageModeShared] autorelease];
    MTLBuffer *intermediate=[[device newBufferWithLength:bytes options:MTLResourceStorageModeShared] autorelease];
    MTLBuffer *dst=[[device newBufferWithLength:bytes options:MTLResourceStorageModeShared] autorelease];
    MTLBuffer *prefix=[[device newBufferWithLength:bytes options:MTLResourceStorageModeShared] autorelease];
    MTLBuffer *spare=[[device newBufferWithLength:bytes options:MTLResourceStorageModeShared] autorelease];
    CHECK(gate && fence && src.contents && intermediate.contents && dst.contents && prefix.contents && spare.contents);
    memset(src.contents,0xa6,bytes);
    memset(intermediate.contents,0,bytes);
    memset(dst.contents,0,bytes);
    MTLCommandBuffer *producer=[writeQueue commandBuffer], *consumer=[readQueue commandBuffer];
    [producer encodeWaitForEvent:gate value:8];
    id<MTLBlitCommandEncoder> prepare=[producer blitCommandEncoder];
    copy(prepare,src,spare,bytes);
    [prepare endEncoding];
    id<MTLBlitCommandEncoder> write=[producer blitCommandEncoder];
    copy(write,src,intermediate,bytes);
    [write updateFence:fence];
    [write endEncoding];
    id<MTLBlitCommandEncoder> independent=[consumer blitCommandEncoder];
    copy(independent,src,prefix,bytes);
    [independent endEncoding];
    id<MTLBlitCommandEncoder> read=[consumer blitCommandEncoder];
    [read waitForFence:fence];
    copy(read,intermediate,dst,bytes);
    [read endEncoding];
    [producer commit];
    [consumer commit];
    CHECK(producer.status==MTLCommandBufferStatusCommitted && consumer.status==MTLCommandBufferStatusCommitted);
    id<MTLCommandQueue> third=[[device newCommandQueue] autorelease];
    MTLCommandBuffer *replacement=[third commandBuffer];
    id<MTLBlitCommandEncoder> advance=[replacement blitCommandEncoder];
    [advance updateFence:fence];
    [advance endEncoding];
    [replacement commit];
    [replacement waitUntilCompleted];
    CHECK(replacement.status==MTLCommandBufferStatusCompleted && consumer.status==MTLCommandBufferStatusCommitted);
    CHECK(!memcmp(prefix.contents,src.contents,bytes) && ((uint8_t *)dst.contents)[0]==0);
    gate.signaledValue=8;
    [consumer waitUntilCompleted];
    [producer waitUntilCompleted];
    CHECK(producer.status==MTLCommandBufferStatusCompleted && consumer.status==MTLCommandBufferStatusCompleted);
    CHECK(!memcmp(src.contents,dst.contents,bytes) && !memcmp(src.contents,spare.contents,bytes));
    puts("queued consumer waited for its producer across Metal queues through fence reuse");
    return YES;
}

static BOOL failedFence(id<MTLDevice> device,id<MTLCommandQueue> source,id<MTLCommandQueue> destination) {
    id<MTLSharedEvent> gate=[[device newSharedEvent] autorelease];
    id<MTLFence> fence=[[device newFence] autorelease];
    MTLTextureDescriptor *desc=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm
                                                                               width:8 height:8 mipmapped:NO];
    desc.usage=MTLTextureUsageShaderRead;
    MTLTexture *empty=[[device newTextureWithDescriptor:desc] autorelease];
    MTLBuffer *buffer=[[device newBufferWithLength:2048 options:MTLResourceStorageModeShared] autorelease];
    CHECK(gate && fence && empty && buffer);
    MTLCommandBuffer *producer=[source commandBuffer];
    [producer encodeWaitForEvent:gate value:17];
    id<MTLBlitCommandEncoder> write=[producer blitCommandEncoder];
    [write copyFromTexture:empty sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0)
        sourceSize:MTLSizeMake(8,8,1) toBuffer:buffer destinationOffset:0 destinationBytesPerRow:256 destinationBytesPerImage:2048];
    [write updateFence:fence];
    [write endEncoding];
    [producer commit];
    MTLCommandBuffer *consumer=[destination commandBuffer];
    id<MTLBlitCommandEncoder> read=[consumer blitCommandEncoder];
    [read waitForFence:fence];
    [read endEncoding];
    [consumer commit];
    CHECK(consumer.status==MTLCommandBufferStatusCommitted);
    gate.signaledValue=17;
    [producer waitUntilCompleted];
    [consumer waitUntilCompleted];
    CHECK(producer.status==MTLCommandBufferStatusError && consumer.status==MTLCommandBufferStatusError);
    CHECK([consumer.error.localizedDescription containsString:@"fence producing pass failed"]);
    MTLCommandBuffer *uninitialized=[destination commandBuffer];
    id<MTLBlitCommandEncoder> wait=[uninitialized blitCommandEncoder];
    id<MTLFence> fresh=[[device newFence] autorelease];
    [wait waitForFence:fresh];
    [wait endEncoding];
    [uninitialized commit];
    CHECK(uninitialized.status==MTLCommandBufferStatusError &&
          [uninitialized.error.localizedDescription containsString:@"no committed or earlier producing pass"]);
    puts("failed and uninitialized producers reject dependent waits");
    return YES;
}

int main(void) {
    @autoreleasepool {
        id<MTLDevice> device=MTLCreateSystemDefaultDevice();
        if(!device)return 77;
        id<MTLCommandQueue> source=[[device newCommandQueue] autorelease],destination=[[device newCommandQueue] autorelease];
        @try {
            if(!source || !destination || !mixedPasses(device,source) ||
               !crossQueues(device,source,destination) || !failedFence(device,source,destination))return 1;
        } @catch(NSException *exception) {
            fprintf(stderr,"Metal fence exception: %s\n",exception.reason.UTF8String);
            return 1;
        }
        mine_gfx_stats stats={0};
        return [(id)device mineGetGraphicsStats:&stats] && stats.validation_errors==0 ? 0 : 1;
    }
}
