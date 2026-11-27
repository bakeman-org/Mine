/* SPDX-License-Identifier: MIT -- compile in one guest process; create and execute in another. */
#import <Metal/Metal.h>
#include <stdio.h>
#include <string.h>

#define CHECK(condition) do { if (!(condition)) { \
    fprintf(stderr,"binary archive line %d: %s (%s)\n",__LINE__,#condition, \
        error ? error.localizedDescription.UTF8String : "no Metal error"); return 1; \
} } while (0)

int main(int argc,char **argv) {
    if (argc!=3) return 2;
    @autoreleasepool {
        NSError *error=nil;
        id<MTLDevice> device=[MTLCreateSystemDefaultDevice() autorelease];
        if (!device) return 77;
        NSURL *url=[NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[2]]];
        MTLBinaryArchiveDescriptor *desc=[[[MTLBinaryArchiveDescriptor alloc] init] autorelease];
        const BOOL writing=strcmp(argv[1],"write")==0;
        if (!writing) desc.url=url;
        id<MTLBinaryArchive> archive=[[device newBinaryArchiveWithDescriptor:desc error:&error] autorelease];
        if (!strcmp(argv[1],"invalid")) {
            CHECK(!archive && [error.domain isEqual:MTLBinaryArchiveDomain] && error.code==MTLBinaryArchiveErrorInvalidFile);
            return 0;
        }
        CHECK(archive && !error && archive.device==device);
        NSString *source=@"#include <metal_stdlib>\nusing namespace metal;\n"
          "struct VIn { float4 p [[attribute(0)]]; };\n"
          "struct VOut { float4 p [[position]]; float4 pass [[user(locn0)]]; };\n"
          "struct FIn { float4 pass [[user(locn0)]]; };\n"
          "struct FOut { float4 color [[color(0)]]; };\n"
          "vertex VOut archiveVertex(VIn a [[stage_in]]) { VOut o={}; o.p=a.p; o.pass=float4(1,0,0,1); return o; }\n"
          "fragment FOut archiveFragment(FIn a [[stage_in]]) { FOut o={}; o.color=a.pass; return o; }\n"
          "kernel void archiveKernel(texture2d<float, access::write> dst [[texture(0)]],"
          " uint2 i [[thread_position_in_grid]]) { dst.write(float4(1.25,2.5,4.0,1.0), i); }";
        id<MTLLibrary> library=[[device newLibraryWithSource:source options:nil error:&error] autorelease];
        CHECK(library && !error);
        MTLRenderPipelineDescriptor *render=[[[MTLRenderPipelineDescriptor alloc] init] autorelease];
        render.vertexFunction=[[library newFunctionWithName:@"archiveVertex"] autorelease];
        render.fragmentFunction=[[library newFunctionWithName:@"archiveFragment"] autorelease];
        MTLVertexDescriptor *layout=[MTLVertexDescriptor vertexDescriptor];
        layout.attributes[0].format=MTLVertexFormatFloat4;
        layout.layouts[0].stride=16;
        render.vertexDescriptor=layout;
        render.colorAttachments[0].pixelFormat=MTLPixelFormatRGBA8Unorm;
        MTLComputePipelineDescriptor *compute=[[[MTLComputePipelineDescriptor alloc] init] autorelease];
        compute.computeFunction=[[library newFunctionWithName:@"archiveKernel"] autorelease];
        CHECK(render.vertexFunction && render.fragmentFunction && compute.computeFunction);
        if (writing) {
            // Preexisting process-local PSOs still have to populate this archive's cache.
            CHECK([[device newRenderPipelineStateWithDescriptor:render error:&error] autorelease]);
            CHECK([[device newComputePipelineStateWithDescriptor:compute error:&error] autorelease]);
            CHECK([archive addRenderPipelineFunctionsWithDescriptor:render error:&error]);
            CHECK([archive addComputePipelineFunctionsWithDescriptor:compute error:&error]);
            CHECK([archive addComputePipelineFunctionsWithDescriptor:compute error:&error]);
            CHECK([archive serializeToURL:url error:&error] && !error);
            puts("Metal binary archive compiled and serialized");
            return 0;
        }

        id<MTLBinaryArchive> empty=[[device newBinaryArchiveWithDescriptor:nil error:&error] autorelease];
        CHECK(empty);
        render.binaryArchives=@[empty,archive];
        compute.binaryArchives=@[empty,archive];
        const MTLPipelineOption strict=MTLPipelineOptionFailOnBinaryArchiveMiss;
        MTLRenderPipelineState *graphics=[[device newRenderPipelineStateWithDescriptor:render
            options:strict reflection:NULL error:&error] autorelease];
        CHECK(graphics && !error);
        id<MTLComputePipelineState> kernel=[[device newComputePipelineStateWithDescriptor:compute
            options:strict reflection:NULL error:&error] autorelease];
        CHECK(kernel && !error);
        MTLRenderPipelineDescriptor *changed=[[render copy] autorelease];
        changed.colorAttachments[0].writeMask=MTLColorWriteMaskRed;
        CHECK(![device newRenderPipelineStateWithDescriptor:changed options:strict reflection:NULL error:&error] &&
              error.code==MTLBinaryArchiveErrorUnexpectedElement && [error.domain isEqual:MTLBinaryArchiveDomain]);
        CHECK([[device newRenderPipelineStateWithDescriptor:changed error:&error] autorelease] && !error);
        NSString *different=[source stringByReplacingOccurrencesOfString:@"1.25" withString:@"1.5"];
        id<MTLLibrary> other=[[device newLibraryWithSource:different options:nil error:&error] autorelease];
        CHECK(other);
        MTLComputePipelineDescriptor *miss=[[compute copy] autorelease];
        miss.computeFunction=[[other newFunctionWithName:@"archiveKernel"] autorelease];
        CHECK(miss.computeFunction);
        CHECK(![device newComputePipelineStateWithDescriptor:miss options:strict reflection:NULL error:&error] &&
              error.code==MTLBinaryArchiveErrorUnexpectedElement && [error.domain isEqual:MTLBinaryArchiveDomain]);
        CHECK([[device newComputePipelineStateWithDescriptor:miss error:&error] autorelease] && !error);
        [miss reset];
        CHECK(!miss.binaryArchives.count);

        id<MTLCommandQueue> queue=[[device newCommandQueue] autorelease];
        MTLBuffer *result=[[device newBufferWithLength:256 options:MTLResourceStorageModeShared] autorelease];
        MTLBuffer *pixels=[[device newBufferWithLength:8*256 options:MTLResourceStorageModeShared] autorelease];
        float points[]={-1,-1,0,1, 3,-1,0,1, -1,3,0,1};
        MTLBuffer *vertex=[[device newBufferWithBytes:points length:sizeof(points)
                                             options:MTLResourceStorageModeShared] autorelease];
        MTLTextureDescriptor *textureDesc=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm
            width:8 height:8 mipmapped:NO];
        textureDesc.usage=MTLTextureUsageRenderTarget;
        textureDesc.storageMode=MTLStorageModePrivate;
        MTLTexture *texture=[[device newTextureWithDescriptor:textureDesc] autorelease];
        MTLTextureDescriptor *computeTextureDesc=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA32Float
            width:4 height:1 mipmapped:NO];
        computeTextureDesc.usage=MTLTextureUsageShaderWrite;
        computeTextureDesc.storageMode=MTLStorageModePrivate;
        MTLTexture *computeTexture=[[device newTextureWithDescriptor:computeTextureDesc] autorelease];
        CHECK(queue && result && pixels && vertex && texture && computeTexture);
        MTLCommandBuffer *command=[queue commandBuffer];
        id<MTLComputeCommandEncoder> dispatch=[command computeCommandEncoder];
        [dispatch setComputePipelineState:kernel];
        [dispatch setTexture:computeTexture atIndex:0];
        [dispatch dispatchThreadgroups:MTLSizeMake(4,1,1) threadsPerThreadgroup:MTLSizeMake(1,1,1)];
        [dispatch endEncoding];
        MTLRenderPassDescriptor *pass=[MTLRenderPassDescriptor renderPassDescriptor];
        pass.colorAttachments[0].texture=texture;
        pass.colorAttachments[0].loadAction=MTLLoadActionClear;
        pass.colorAttachments[0].storeAction=MTLStoreActionStore;
        MTLRenderCommandEncoder *drawing=[command renderCommandEncoderWithDescriptor:pass];
        [drawing setRenderPipelineState:graphics];
        [drawing setVertexBuffer:vertex offset:0 atIndex:0];
        [drawing drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
        [drawing endEncoding];
        id<MTLBlitCommandEncoder> read=[command blitCommandEncoder];
        [read copyFromTexture:computeTexture sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0)
                    sourceSize:MTLSizeMake(4,1,1) toBuffer:result destinationOffset:0
         destinationBytesPerRow:256 destinationBytesPerImage:0];
        [read copyFromTexture:texture sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0)
                    sourceSize:MTLSizeMake(8,8,1) toBuffer:pixels destinationOffset:0
         destinationBytesPerRow:256 destinationBytesPerImage:0];
        [read endEncoding];
        [command commit];
        [command waitUntilCompleted];
        error=command.error;
        CHECK(command.status==MTLCommandBufferStatusCompleted && !error);
        const float *values=result.contents;
        for (unsigned i=0;i<4;++i)
            CHECK(!memcmp(values+i*4,(float[]){1.25f,2.5f,4.0f,1.0f},16));
        const uint8_t *output=pixels.contents;
        CHECK(!memcmp(output+4*256+4*4,(uint8_t[]){255,0,0,255},4));
        puts("Metal binary archive loaded, strict misses verified, render and compute executed");
        return 0;
    }
}
