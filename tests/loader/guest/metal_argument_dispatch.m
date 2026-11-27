/* SPDX-License-Identifier: MIT */
#import <Metal/Metal.h>
#include <stdio.h>

static MTLTexture *pixel(id<MTLDevice> device,const unsigned char color[4]) {
    MTLTextureDescriptor *desc=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm
                                                                                width:1 height:1 mipmapped:NO];
    desc.usage=MTLTextureUsageShaderRead;
    MTLTexture *texture=[device newTextureWithDescriptor:desc];
    [texture replaceRegion:MTLRegionMake2D(0,0,1,1) mipmapLevel:0 withBytes:color bytesPerRow:4];
    return texture;
}

int main(int argc,char **argv) { @autoreleasepool {
    if (argc!=2) return 2;
    id<MTLDevice> device=MTLCreateSystemDefaultDevice();
    if (!device) return 77;
    NSError *error=nil;
    id<MTLLibrary> library=[device newLibraryWithFile:[NSString stringWithUTF8String:argv[1]] error:&error];
    id<MTLFunction> function=[library newFunctionWithName:@"argument_dispatch"];
    id<MTLArgumentEncoder> arguments=[function newArgumentEncoderWithBufferIndex:2];
    if (arguments.encodedLength!=24 || arguments.alignment!=8) {
        fprintf(stderr,"Unexpected Metal argument buffer layout\n");return 1;
    }
    id<MTLComputePipelineState> pipeline=[device newComputePipelineStateWithFunction:function error:&error];
    if (!pipeline) {fprintf(stderr,"Compute pipeline failed: %s\n",error.localizedDescription.UTF8String);return 1;}
    MTLBuffer *records=[device newBufferWithLength:128 options:MTLResourceStorageModeShared];
    MTLBuffer *input=[device newBufferWithLength:64 options:MTLResourceStorageModeShared];
    MTLBuffer *output=[device newBufferWithLength:16 options:MTLResourceStorageModeShared];
    float *values=input.contents,*result=output.contents;
    values[0]=-100.0f; values[1]=4.0f;
    result[0]=result[1]=result[2]=result[3]=-9.0f;
    const unsigned char green[]={0,255,0,255},red[]={255,0,0,255};
    MTLTexture *direct=pixel(device,red), *indirect=pixel(device,green);
    // Logical record 2, beginning at offset 72. Keep the earlier record a valid
    // but distinguishable source so that a lost base offset cannot pass.
    [arguments setArgumentBuffer:records offset:0];
    [arguments setBuffer:input offset:0 atIndex:1];
    [arguments setTexture:direct atIndex:3];
    *(float *)[arguments constantDataAtIndex:5]=-10.0f;
    [arguments setArgumentBuffer:records startOffset:24 arrayElement:2];
    [arguments setBuffer:input offset:4 atIndex:1];
    [arguments setTexture:indirect atIndex:3];
    *(float *)[arguments constantDataAtIndex:5]=0.5f;
    [arguments release];
    [input release];[indirect release];
    id<MTLCommandQueue> queue=[device newCommandQueue];
    MTLCommandBuffer *command=[queue commandBuffer];
    id<MTLComputeCommandEncoder> encoder=[command computeCommandEncoder];
    [encoder setComputePipelineState:pipeline];
    [encoder setBuffer:output offset:0 atIndex:0];
    [encoder setTexture:direct atIndex:0];
    [encoder setBuffer:records offset:72 atIndex:2];
    [encoder dispatchThreadgroups:MTLSizeMake(1,1,1) threadsPerThreadgroup:MTLSizeMake(1,1,1)];
    [encoder endEncoding];[command commit];[command waitUntilCompleted];
    BOOL ok=!command.error && result[0]==7.5f && result[1]==-9 && result[2]==-9 && result[3]==-9;
    printf("result=%g guard=%g command=%s\n",result[0],result[1],command.error ? command.error.localizedDescription.UTF8String : "completed");
    [queue release];[output release];[records release];[direct release];[pipeline release];[function release];[library release];[device release];
    return ok ? 0 : 1;
} }
