/* SPDX-License-Identifier: MIT */
#import <Metal/Metal.h>
#include <mine_gfx.h>
#include <stdio.h>
#include <stdint.h>

@interface NSObject (MetalDiagnostics)
- (BOOL)mineGetGraphicsStats:(mine_gfx_stats *)stats;
- (BOOL)mineGetGraphicsInteropStats:(mine_gfx_interop_stats *)stats;
@end

static uint32_t pair(unsigned x,unsigned y) { return x | (y<<16); }

enum { pitch=32, rows=15, words=8, cells=pitch*rows*words };
static const uint32_t guard=0xcafebabe;

static void fillGuard(MTLBuffer *buffer) {
    uint32_t *values=buffer.contents;
    for (size_t i=0;i<cells+2;++i) values[i]=guard;
}

static MTLBuffer *guardedOutput(id<MTLDevice> device) {
    MTLBuffer *buffer=[device newBufferWithLength:(cells+2)*4 options:MTLResourceStorageModeShared];
    uint32_t *values=buffer.contents;
    if (!values) { [buffer release]; return nil; }
    fillGuard(buffer);
    return [buffer autorelease];
}

static BOOL verifyExchange(const uint32_t *values,unsigned width,unsigned height,unsigned lx,unsigned ly) {
    if (values[0]!=guard || values[cells+1]!=guard) return NO;
    for (unsigned y=0;y<rows;++y) for (unsigned x=0;x<pitch;++x) {
        uint32_t expected[words];
        for (unsigned i=0;i<words;++i) expected[i]=guard;
        if (x<width && y<height) {
            unsigned ax=width-x/lx*lx,ay=height-y/ly*ly;
            if (ax>lx) ax=lx;
            if (ay>ly) ay=ly;
            unsigned lane=x%lx+(y%ly)*ax,peer=(lane+ax*ay/2+1)%(ax*ay);
            expected[0]=(y/ly*ly+peer/ax)*pitch+x/lx*lx+peer%ax;
            expected[1]=pair(x/lx,y/ly); expected[2]=pair(x%lx,y%ly);
            expected[3]=pair(ax,ay); expected[4]=pair(lx,ly);
            expected[5]=pair(width,height); expected[6]=pair((width+lx-1)/lx,(height+ly-1)/ly);
            expected[7]=lane;
        }
        for (unsigned i=0;i<words;++i) {
            uint32_t value=values[1+(y*pitch+x)*words+i];
            if (value!=expected[i]) {
                fprintf(stderr,"%ux%u at (%u,%u) word %u got %x expected %x\n",
                        width,height,x,y,i,value,expected[i]);
                return NO;
            }
        }
    }
    return YES;
}

static BOOL exchange(id<MTLDevice> device,id<MTLCommandQueue> queue,id<MTLComputePipelineState> pipeline,
                     unsigned width,unsigned height,unsigned lx,unsigned ly,BOOL groupMode,
                     id<MTLComputePipelineState> producer,BOOL transfer) {
    MTLBuffer *out=guardedOutput(device);
    if (!out) return NO;
    MTLBuffer *arguments=producer
        ? [[device newBufferWithLength:64 options:MTLResourceStorageModePrivate] autorelease] : nil;
    if (producer && (!arguments || arguments.contents)) return NO;
    mine_gfx_stats before={0},after={0};
    mine_gfx_interop_stats interopBefore={0},interopAfter={0};
    if (producer && (![(id)device mineGetGraphicsStats:&before] ||
                     ![(id)device mineGetGraphicsInteropStats:&interopBefore])) return NO;
    uint32_t *values=out.contents;
    MTLCommandBuffer *command=[queue commandBuffer];
    id<MTLComputeCommandEncoder> encoder=[command computeCommandEncoder];
    NSUInteger argumentOffset=16;
    if (producer) {
        MTLDispatchThreadgroupsIndirectArguments request={{width/lx,height/ly,1}};
        [encoder setComputePipelineState:producer];
        [encoder setBuffer:arguments offset:argumentOffset atIndex:0];
        [encoder setBytes:&request length:sizeof(request) atIndex:1];
        [encoder dispatchThreadgroups:MTLSizeMake(1,1,1) threadsPerThreadgroup:MTLSizeMake(1,1,1)];
        if (transfer) {
            [encoder endEncoding];
            id<MTLBlitCommandEncoder> blit=[command blitCommandEncoder];
            [blit copyFromBuffer:arguments sourceOffset:argumentOffset
                        toBuffer:arguments destinationOffset:32 size:sizeof(request)];
            [blit endEncoding];
            argumentOffset=32;
            encoder=[command computeCommandEncoder];
        }
    }
    [encoder setComputePipelineState:pipeline];
    [encoder setBuffer:nil offset:0 atIndex:1];
    [encoder setBuffer:out offset:4 atIndex:0];
    [encoder setThreadgroupMemoryLength:lx*ly*4 atIndex:0];
    if (arguments)
        [encoder dispatchThreadgroupsWithIndirectBuffer:arguments indirectBufferOffset:argumentOffset
                                   threadsPerThreadgroup:MTLSizeMake(lx,ly,1)];
    else if (groupMode)
        [encoder dispatchThreadgroups:MTLSizeMake(width/lx,height/ly,1) threadsPerThreadgroup:MTLSizeMake(lx,ly,1)];
    else
        [encoder dispatchThreads:MTLSizeMake(width,height,1) threadsPerThreadgroup:MTLSizeMake(lx,ly,1)];
    [encoder endEncoding];[command commit];[command waitUntilCompleted];
    if (command.error) { fprintf(stderr,"%s\n",command.error.localizedDescription.UTF8String); return NO; }
    if (producer && (![(id)device mineGetGraphicsStats:&after] ||
                     ![(id)device mineGetGraphicsInteropStats:&interopAfter] ||
                     after.queue_submits-before.queue_submits!=1 || after.validation_errors ||
                     interopAfter.cpu_readbacks!=interopBefore.cpu_readbacks)) {
        fprintf(stderr,"Indirect dispatch submits=%llu validation=%u readbacks=%llu\n",
                (unsigned long long)(after.queue_submits-before.queue_submits),after.validation_errors,
                (unsigned long long)(interopAfter.cpu_readbacks-interopBefore.cpu_readbacks));
        return NO;
    }
    return verifyExchange(values,width,height,lx,ly);
}

static BOOL finishICB(MTLCommandBuffer *command,id<MTLComputeCommandEncoder> encoder) {
    [encoder endEncoding]; [command commit]; [command waitUntilCompleted];
    if (command.error) fprintf(stderr,"Compute ICB: %s\n",command.error.localizedDescription.UTF8String);
    return command.status==MTLCommandBufferStatusCompleted;
}

static BOOL gpuSelectedICB(id<MTLDevice> device,id<MTLCommandQueue> queue,id<MTLComputePipelineState> producer,
                           id<MTLIndirectCommandBuffer> icb,MTLBuffer *full,MTLBuffer *partial,MTLBuffer *excluded) {
    MTLBuffer *range=[[device newBufferWithLength:64 options:MTLResourceStorageModePrivate] autorelease];
    if (!range||range.contents) return NO;
    // The first case rewrites the same GPU range between two executions, which
    // must sample the range at their own positions in a single command buffer.
    const struct {
        MTLIndirectCommandBufferExecutionRange ranges[2];
        unsigned count;
        BOOL full,partial;
    } cases[]={
        {{{23,1},{10024,1}},2,YES,YES},
        {{{23,1}},1,YES,NO},
        {{{10024,1}},1,NO,YES},
        {{{0,0}},1,NO,NO},
        {{{11999,2}},1,NO,NO},
        {{{UINT32_MAX,2}},1,NO,NO},
    };
    for (unsigned i=0;i<sizeof(cases)/sizeof(cases[0]);++i) {
        fillGuard(full); fillGuard(partial);
        mine_gfx_stats before={0},after={0};
        mine_gfx_interop_stats readBefore={0}, readAfter={0};
        if (![(id)device mineGetGraphicsStats:&before] || ![(id)device mineGetGraphicsInteropStats:&readBefore]) return NO;
        MTLCommandBuffer *command=[queue commandBuffer];
        id<MTLComputeCommandEncoder> encoder=[command computeCommandEncoder];
        for (unsigned j=0;j<cases[i].count;++j) {
            const MTLIndirectCommandBufferExecutionRange requested=cases[i].ranges[j];
            const uint32_t encoded[]={requested.location,requested.length,0xcafebabe};
            [encoder setComputePipelineState:producer];
            [encoder setBuffer:range offset:20 atIndex:0];
            [encoder setBytes:encoded length:sizeof(encoded) atIndex:1];
            [encoder dispatchThreadgroups:MTLSizeMake(1,1,1) threadsPerThreadgroup:MTLSizeMake(1,1,1)];
            [encoder executeCommandsInBuffer:icb indirectBuffer:range indirectBufferOffset:20];
        }
        if (!finishICB(command,encoder) || ![(id)device mineGetGraphicsStats:&after] ||
            ![(id)device mineGetGraphicsInteropStats:&readAfter]) return NO;
        if (after.queue_submits-before.queue_submits!=1 || after.validation_errors ||
            readAfter.cpu_readbacks!=readBefore.cpu_readbacks ||
            !verifyExchange(full.contents,cases[i].full?12:0,6,4,3) ||
            !verifyExchange(partial.contents,cases[i].partial?19:0,13,8,8) ||
            !verifyExchange(excluded.contents,0,0,4,3)) {
            fprintf(stderr,"GPU-selected ICB case %u: submits=%llu validation=%u readbacks=%llu\n",i,
                    (unsigned long long)(after.queue_submits-before.queue_submits),after.validation_errors,
                    (unsigned long long)(readAfter.cpu_readbacks-readBefore.cpu_readbacks));
            return NO;
        }
    }
    fillGuard(full); fillGuard(partial);
    puts("GPU-selected compute ICB: exact tail groups, private rewritten range, empty/invalid ranges, one submit, zero readbacks");
    return YES;
}

static BOOL indirectCommandBuffer(id<MTLDevice> device,id<MTLCommandQueue> queue,id<MTLFunction> kernel,
                                  id<MTLComputePipelineState> direct,id<MTLComputePipelineState> producer) {
    MTLComputePipelineDescriptor *pipelineDescriptor=[[[MTLComputePipelineDescriptor alloc] init] autorelease];
    pipelineDescriptor.computeFunction=kernel;
    pipelineDescriptor.supportIndirectCommandBuffers=YES;
    MTLComputePipelineDescriptor *copied=[pipelineDescriptor copy];
    [pipelineDescriptor reset];
    if (pipelineDescriptor.supportIndirectCommandBuffers || !copied.supportIndirectCommandBuffers ||
        direct.supportIndirectCommandBuffers) { [copied release]; return NO; }
    NSError *error=nil;
    id<MTLComputePipelineState> indirect=[[device newComputePipelineStateWithDescriptor:copied error:&error] autorelease];
    [copied release];
    if (!indirect.supportIndirectCommandBuffers) return NO;

    MTLIndirectCommandBufferDescriptor *descriptor=[[[MTLIndirectCommandBufferDescriptor alloc] init] autorelease];
    descriptor.commandTypes=MTLIndirectCommandTypeConcurrentDispatch|MTLIndirectCommandTypeConcurrentDispatchThreads;
    descriptor.maxKernelBufferBindCount=1;
    descriptor.maxKernelThreadgroupMemoryBindCount=1;
    id<MTLIndirectCommandBuffer> icb=[[device newIndirectCommandBufferWithDescriptor:descriptor
                                      maxCommandCount:12000 options:MTLResourceStorageModeShared] autorelease];
    if (!icb || icb.size!=12000) return NO;
    MTLBuffer *full=guardedOutput(device), *partial=guardedOutput(device);
    MTLBuffer *parent=guardedOutput(device), *excluded=guardedOutput(device);
    if (!full || !partial || !parent || !excluded) return NO;
    id<MTLIndirectComputeCommand> first=[icb indirectComputeCommandAtIndex:23];
    id<MTLIndirectComputeCommand> tail=[icb indirectComputeCommandAtIndex:10024];
    id<MTLIndirectComputeCommand> outside=[icb indirectComputeCommandAtIndex:2];
    [first setComputePipelineState:indirect];
    [first setKernelBuffer:full offset:4 atIndex:0];
    [first setThreadgroupMemoryLength:48 atIndex:0];
    [first concurrentDispatchThreadgroups:MTLSizeMake(3,2,1) threadsPerThreadgroup:MTLSizeMake(4,3,1)];
    [tail setComputePipelineState:indirect];
    [tail setKernelBuffer:partial offset:4 atIndex:0];
    [tail setThreadgroupMemoryLength:256 atIndex:0];
    [tail setBarrier];
    [tail concurrentDispatchThreads:MTLSizeMake(19,13,1) threadsPerThreadgroup:MTLSizeMake(8,8,1)];
    [outside setComputePipelineState:indirect];
    [outside setKernelBuffer:excluded offset:4 atIndex:0];
    [outside setThreadgroupMemoryLength:48 atIndex:0];
    [outside concurrentDispatchThreadgroups:MTLSizeMake(1,1,1) threadsPerThreadgroup:MTLSizeMake(4,3,1)];
    if (!gpuSelectedICB(device,queue,producer,icb,full,partial,excluded)) return NO;

    mine_gfx_stats before={0},after={0};
    if (![(id)device mineGetGraphicsStats:&before]) return NO;
    MTLCommandBuffer *command=[queue commandBuffer];
    id<MTLComputeCommandEncoder> encoder=[command computeCommandEncoder];
    [encoder setComputePipelineState:direct];
    [encoder setBuffer:parent offset:4 atIndex:0];
    [encoder setThreadgroupMemoryLength:48 atIndex:0];
    [encoder executeCommandsInBuffer:icb withRange:NSMakeRange(23,10002)];
    [encoder dispatchThreads:MTLSizeMake(2,1,1) threadsPerThreadgroup:MTLSizeMake(4,3,1)];
    if (!finishICB(command,encoder) || ![(id)device mineGetGraphicsStats:&after] ||
        after.queue_submits-before.queue_submits!=1 || after.validation_errors ||
        !verifyExchange(full.contents,12,6,4,3) || !verifyExchange(partial.contents,19,13,8,8) ||
        !verifyExchange(parent.contents,2,1,4,3) || !verifyExchange(excluded.contents,0,0,4,3)) return NO;

    [icb resetWithRange:NSMakeRange(23,1)];
    if (first!=[icb indirectComputeCommandAtIndex:23]) return NO;
    [first setComputePipelineState:indirect];
    [first setKernelBuffer:excluded offset:4 atIndex:0];
    [first setThreadgroupMemoryLength:48 atIndex:0];
    [first setBarrier];
    [first clearBarrier];
    [first concurrentDispatchThreads:MTLSizeMake(2,1,1) threadsPerThreadgroup:MTLSizeMake(4,3,1)];
    [tail reset];
    command=[queue commandBuffer];
    encoder=[command computeCommandEncoder];
    [encoder executeCommandsInBuffer:icb withRange:NSMakeRange(23,10002)];
    if (!finishICB(command,encoder) || !verifyExchange(excluded.contents,2,1,4,3)) return NO;

    descriptor.inheritPipelineState=YES;
    descriptor.inheritBuffers=YES;
    id<MTLIndirectCommandBuffer> inheriting=[[device newIndirectCommandBufferWithDescriptor:descriptor
                                             maxCommandCount:1 options:MTLResourceStorageModeShared] autorelease];
    if(!inheriting) return NO;
    id<MTLIndirectComputeCommand> inherited=[inheriting indirectComputeCommandAtIndex:0];
    [inherited setThreadgroupMemoryLength:48 atIndex:0];
    [inherited concurrentDispatchThreadgroups:MTLSizeMake(2,1,1) threadsPerThreadgroup:MTLSizeMake(4,3,1)];
    MTLBuffer *inheritedOut=guardedOutput(device);
    if (!inheritedOut) return NO;
    command=[queue commandBuffer];
    encoder=[command computeCommandEncoder];
    [encoder setComputePipelineState:indirect];
    [encoder setBuffer:inheritedOut offset:4 atIndex:0];
    [encoder executeCommandsInBuffer:inheriting withRange:NSMakeRange(0,1)];
    if (!finishICB(command,encoder) || !verifyExchange(inheritedOut.contents,8,3,4,3)) return NO;
    puts("Compute ICB: sparse range, full/partial groups, native barrier, reset, inheritance, one submission");
    return YES;
}

int main(int argc,char **argv) { @autoreleasepool {
    if (argc!=2) return 2;
    id<MTLDevice> device=MTLCreateSystemDefaultDevice();
    if (!device) return 77;
    NSError *error=nil;
    id<MTLLibrary> lib=[device newLibraryWithFile:[NSString stringWithUTF8String:argv[1]] error:&error];
    id<MTLFunction> fn=[lib newFunctionWithName:@"barrier_regions"];
    id<MTLComputePipelineState> pipeline=[device newComputePipelineStateWithFunction:fn error:&error];
    if (!pipeline) {fprintf(stderr,"Pipeline: %s\n",error.localizedDescription.UTF8String);return 3;}
    id<MTLFunction> writer=[lib newFunctionWithName:@"prepare_indirect_groups"];
    id<MTLComputePipelineState> producer=[device newComputePipelineStateWithFunction:writer error:&error];
    if (!producer) {fprintf(stderr,"Indirect count producer: %s\n",error.localizedDescription.UTF8String);return 3;}
    id<MTLCommandQueue> queue=[device newCommandQueue];
    if (!exchange(device,queue,pipeline,19,13,8,8,NO,nil,NO) ||
        !exchange(device,queue,pipeline,2,1,4,3,NO,nil,NO) ||
        !exchange(device,queue,pipeline,12,6,4,3,YES,nil,NO) ||
        !exchange(device,queue,pipeline,0,5,4,3,NO,nil,NO) ||
        !exchange(device,queue,pipeline,19,13,8,8,NO,nil,NO)) return 4;
    if (!exchange(device,queue,pipeline,12,6,4,3,YES,producer,NO) ||
        !exchange(device,queue,pipeline,20,3,4,3,YES,producer,YES) ||
        !exchange(device,queue,pipeline,0,6,4,3,YES,producer,NO) ||
        !exchange(device,queue,pipeline,8,9,4,3,YES,producer,NO)) return 5;
    if (!indirectCommandBuffer(device,queue,fn,pipeline,producer)) return 6;
    printf("%s direct/indirect barrier exchange, private GPU arguments, grid built-ins and guards passed\n",
           device.name.UTF8String);
    [producer release];[writer release];
    [queue release];[pipeline release];[fn release];[lib release];[device release];
    return 0;
} }
