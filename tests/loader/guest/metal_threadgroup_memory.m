/* SPDX-License-Identifier: MIT */
#include "cocoa_check.h"
#import <Metal/Metal.h>
#include <stdio.h>
#include <sys/mman.h>
#include <unistd.h>

static void checkLegacyDeviceInfo(void) {
    size_t page = getpagesize();
    char *mapping = mmap(NULL, 2 * page, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
    CHECK(mapping != MAP_FAILED);
    CHECK(!mprotect(mapping + page, page, PROT_NONE));
    // Match the old record size exactly. No bytes are mapped for the V2 tail.
    mine_metal_device_info *legacy = (void *)(mapping + page - MINE_METAL_DEVICE_INFO_V1_SIZE);
    legacy->struct_size = MINE_METAL_DEVICE_INFO_V1_SIZE;
    mine_metal_handle handle = 0;
    char message[256];
    CHECK(!mine_metal_device_create(0, &handle, legacy, message, sizeof(message)) && handle);
    CHECK(legacy->struct_size == MINE_METAL_DEVICE_INFO_V1_SIZE && legacy->name[0]);
    CHECK(!mine_metal_device_info_get(handle, legacy, message, sizeof(message)));
    mine_metal_device_info current = {.struct_size = sizeof(current)};
    CHECK(!mine_metal_device_info_get(handle, &current, message, sizeof(message)));
    CHECK(current.struct_size == sizeof(current) && current.vendor == legacy->vendor &&
          current.device == legacy->device && current.max_threadgroup_memory_length);
    CHECK(!mine_metal_handle_release(handle, message, sizeof(message)));
    CHECK(!munmap(mapping, 2 * page));
}

static void dispatch(id<MTLComputeCommandEncoder> encoder, MTLBuffer *output,
                     NSUInteger offset, unsigned base, NSUInteger length) {
    [encoder setBuffer:output offset:offset atIndex:0];
    [encoder setBytes:&base length:sizeof(base) atIndex:1];
    [encoder setThreadgroupMemoryLength:length atIndex:0];
    [encoder dispatchThreadgroups:MTLSizeMake(1,1,1) threadsPerThreadgroup:MTLSizeMake(4,1,1)];
}

int main(int argc, char **argv) { @autoreleasepool {
    if (argc!=2) return 2;
    id<MTLDevice> device=MTLCreateSystemDefaultDevice();
    if (!device) return 77;
    checkLegacyDeviceInfo();
    NSUInteger memoryLimit = device.maxThreadgroupMemoryLength;
    MTLSize axes = device.maxThreadsPerThreadgroup;
    CHECK(memoryLimit >= 256 && memoryLimit <= UINT32_MAX - 16);
    CHECK(axes.width && axes.height && axes.depth);
    // This kernel's dynamic float3 array requires a 16-byte stride.
    NSUInteger alignedLimit = memoryLimit - memoryLimit % 16;
    NSError *error=nil;
    id<MTLLibrary> library=[device newLibraryWithFile:[NSString stringWithUTF8String:argv[1]] error:&error];
    id<MTLFunction> f=[library newFunctionWithName:@"shared_exchange"];
    MTLComputePipelineReflection *reflection=nil;
    id<MTLComputePipelineState> pipeline=[device newComputePipelineStateWithFunction:f
        options:MTLPipelineOptionArgumentInfo reflection:&reflection error:&error];
    if (!pipeline) { fprintf(stderr,"Pipeline error: %s\n",error.localizedDescription.UTF8String); return 3; }
    BOOL found=NO;
    for (MTLArgument *arg in reflection.arguments) {
        if (arg.type==MTLArgumentTypeThreadgroupMemory && arg.index==0 && arg.threadgroupMemoryAlignment==16)
            found=YES;
    }
    if (!found) return 4;
    MTLBuffer *buffer=[device newBufferWithLength:64 options:MTLResourceStorageModeShared];
    float *values=buffer.contents;
    for (unsigned i=0;i<16;i++) values[i]=-9;
    id<MTLCommandQueue> queue=[device newCommandQueue];
    MTLCommandBuffer *command=[queue commandBuffer];
    id<MTLComputeCommandEncoder> encoder=[command computeCommandEncoder];
    [encoder setComputePipelineState:pipeline];
    dispatch(encoder,buffer,0,0,64);
    dispatch(encoder,buffer,16,12,256);
    dispatch(encoder,buffer,32,0,alignedLimit);
    [encoder setThreadgroupMemoryLength:0 atIndex:0];
    [encoder endEncoding];[command commit];[command waitUntilCompleted];
    if (command.error) {fprintf(stderr,"%s\n",command.error.localizedDescription.UTF8String);return 5;}
    const float expected[]={1,1,3,3,13,13,15,15,1,1,3,3,-9,-9,-9,-9};
    for (unsigned i=0;i<16;i++)
        if (values[i]!=expected[i]) {fprintf(stderr,"Cell %u got %g expected %g\n",i,values[i],expected[i]);return 6;}
    // Missing active storage and storage over this device's limit must fail before submission.
    for (unsigned n=0;n<2;n++) {
        MTLCommandBuffer *bad=[queue commandBuffer];
        id<MTLComputeCommandEncoder> enc=[bad computeCommandEncoder];
        [enc setComputePipelineState:pipeline];
        BOOL raised=NO;
        @try { dispatch(enc,buffer,0,0,n ? alignedLimit + 16 : 0); }
        @catch (NSException *exception) { raised=YES; }
        if (!raised&&!bad.error) return 7;
    }
    printf("%s: threadgroup memory=%lu bytes; axes=%lux%lux%lu; limit dispatch and V1 ABI passed\n",
           device.name.UTF8String, (unsigned long)memoryLimit, (unsigned long)axes.width,
           (unsigned long)axes.height, (unsigned long)axes.depth);
    [queue release];[buffer release];[pipeline release];[f release];[library release];[device release];
    return 0;
} }
