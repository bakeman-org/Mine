/* SPDX-License-Identifier: MIT -- real Metal command-buffer semantics probe.
 * Exercises the public MTLCommandBuffer lifecycle through the guest ABI:
 * status before commit, enqueue, error domain/codes on a failed command,
 * completion/scheduled handler ordering, and the fact that a failed buffer is
 * never reported as completed. No application code or shader body is used.
 */
#import <Metal/Metal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <mine_gfx.h>
#include <mine/metal_abi.h>

@interface NSObject (CompletionStats)
- (BOOL)mineGetGraphicsStats:(mine_gfx_stats *)stats;
@end

static unsigned checks, failures;
#define CHECK(x) do{checks++;if(!(x)){failures++;fprintf(stderr,"FAIL %d %s\n",__LINE__,#x);}}while(0)

static void copyTextureToBuffer(MTLCommandBuffer *command, MTLTexture *texture, MTLBuffer *buffer) {
    MTLBlitCommandEncoder *blit = [command blitCommandEncoder];
    CHECK(blit != nil);
    [blit copyFromTexture:texture sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0)
                sourceSize:MTLSizeMake(8,8,1) toBuffer:buffer destinationOffset:0
    destinationBytesPerRow:256 destinationBytesPerImage:2048];
    [blit endEncoding];
}

static BOOL containsColor(MTLBuffer *buffer, const unsigned char color[4]) {
    const unsigned char *bytes = buffer.contents;
    if (!bytes) return NO;
    for (size_t y=0;y<8;++y)
        for (size_t x=0;x<8;++x)
            if (memcmp(bytes+y*256+x*4,color,4)) return NO;
    return YES;
}

static void checkCompoundTransfers(id<MTLDevice> device, id<MTLCommandQueue> queue,
                                   MTLRenderPassDescriptor *pass, MTLTextureDescriptor *descriptor) {
    MTLBuffer *red = [device newBufferWithLength:2048 options:MTLResourceStorageModeShared];
    MTLBuffer *blue = [device newBufferWithLength:2048 options:MTLResourceStorageModeShared];
    MTLTexture *uninitialized = [device newTextureWithDescriptor:descriptor];
    CHECK(red && blue && uninitialized);
    if (!red || !blue || !uninitialized) {
        [red release];[blue release];[uninitialized release];
        return;
    }

    MTLCommandBuffer *command = [queue commandBuffer];
    pass.colorAttachments[0].clearColor = MTLClearColorMake(1,0,0,1);
    [[command renderCommandEncoderWithDescriptor:pass] endEncoding];
    copyTextureToBuffer(command,pass.colorAttachments[0].texture,red);
    pass.colorAttachments[0].clearColor = MTLClearColorMake(0,0,1,1);
    [[command renderCommandEncoderWithDescriptor:pass] endEncoding];
    copyTextureToBuffer(command,pass.colorAttachments[0].texture,blue);
    mine_gfx_stats before={0}, after={0};
    CHECK([(id)device mineGetGraphicsStats:&before]);
    [command commit];
    [command waitUntilCompleted];
    CHECK(command.status == MTLCommandBufferStatusCompleted && !command.error);
    CHECK([(id)device mineGetGraphicsStats:&after]);
    CHECK(after.queue_submits-before.queue_submits == 1);
    CHECK(containsColor(red,(unsigned char[]){255,0,0,255}));
    CHECK(containsColor(blue,(unsigned char[]){0,0,255,255}));
    fprintf(stdout,"{\"case\":\"mixed_compound\",\"submits\":%llu}\n",
            (unsigned long long)(after.queue_submits-before.queue_submits));

    // A recording failure on a later leaf preserves the already encoded prefix.
    MTLCommandBuffer *broken = [queue commandBuffer];
    pass.colorAttachments[0].clearColor = MTLClearColorMake(0,1,0,1);
    [[broken renderCommandEncoderWithDescriptor:pass] endEncoding];
    copyTextureToBuffer(broken,uninitialized,blue);
    CHECK([(id)device mineGetGraphicsStats:&before]);
    [broken commit];
    [broken waitUntilCompleted];
    CHECK(broken.status == MTLCommandBufferStatusError && broken.error);
    CHECK([(id)device mineGetGraphicsStats:&after]);
    CHECK(after.queue_submits-before.queue_submits == 1);
    MTLCommandBuffer *read = [queue commandBuffer];
    copyTextureToBuffer(read,pass.colorAttachments[0].texture,blue);
    [read commit];
    [read waitUntilCompleted];
    CHECK(read.status == MTLCommandBufferStatusCompleted);
    CHECK(containsColor(blue,(unsigned char[]){0,255,0,255}));
    [uninitialized release];
    [blue release];
    [red release];
}

static void checkDeferredQueue(id<MTLDevice> device, id<MTLCommandQueue> queue,
                               MTLRenderPassDescriptor *pass) {
    id<MTLEvent> event = [device newEvent];
    if (!event) {
        fprintf(stdout, "{\"case\":\"deferred_queue\",\"skipped\":\"events unavailable\"}\n");
        return;
    }
    id<MTLCommandQueue> producer = [device newCommandQueue];
    CHECK(producer != nil);
    MTLCommandBuffer *waiting = [queue commandBuffer];
    [waiting encodeWaitForEvent:event value:7];
    [waiting commit];
    CHECK(waiting.status == MTLCommandBufferStatusCommitted);

    // Drop the last guest reference to an ordinary render buffer while the
    // earlier wait still blocks it. The queue owns the submission until retirement.
    @autoreleasepool {
        MTLCommandBuffer *drawing = [queue commandBuffer];
        [[drawing renderCommandEncoderWithDescriptor:pass] endEncoding];
        [[drawing renderCommandEncoderWithDescriptor:pass] endEncoding];
        [drawing commit];
        CHECK(drawing.status == MTLCommandBufferStatusCommitted);
    }
    MTLCommandBuffer *empty = [queue commandBuffer];
    [empty commit];
    CHECK(empty.status == MTLCommandBufferStatusCommitted);
    __block unsigned scheduledCalls = 0, completedCalls = 0;
    [empty addScheduledHandler:^(MTLCommandBuffer *buffer) { ++scheduledCalls; }];
    [empty addCompletedHandler:^(MTLCommandBuffer *buffer) {
        [buffer waitUntilCompleted];
        usleep(2000);
        ++completedCalls;
    }];

    // The normal probe is short. Set this to cover a producer delayed beyond
    // the former 10-second CPU scheduling deadline.
    if (getenv("MINE_TEST_DELAYED_METAL_EVENT")) sleep(12);
    CHECK(waiting.status == MTLCommandBufferStatusCommitted);
    CHECK(empty.status == MTLCommandBufferStatusCommitted);
    MTLCommandBuffer *signal = [producer commandBuffer];
    [signal encodeSignalEvent:event value:7];
    [signal commit];
    [empty waitUntilCompleted];
    CHECK(empty.status == MTLCommandBufferStatusCompleted && empty.error == nil);
    CHECK(scheduledCalls == 1 && completedCalls == 1);
    // The GPU reaper publishes completed status independently of the caller.
    for (unsigned i = 0; i < 200 && waiting.status != MTLCommandBufferStatusCompleted; ++i)
        usleep(1000);
    CHECK(waiting.status == MTLCommandBufferStatusCompleted && waiting.error == nil);
    [signal waitUntilCompleted];
    CHECK(signal.status == MTLCommandBufferStatusCompleted);
    __block unsigned lateCalls = 0;
    [waiting addScheduledHandler:^(MTLCommandBuffer *buffer) { ++lateCalls; }];
    [waiting waitUntilScheduled];
    CHECK(lateCalls == 1);
    [producer release];
    [event release];
    fprintf(stdout, "{\"case\":\"deferred_queue\",\"scheduled_handlers\":%u,"
                    "\"completed_handlers\":%u,\"late_handlers\":%u}\n",
            scheduledCalls, completedCalls, lateCalls);
}

int main(int argc, char **argv) {
    uint64_t live[6]={0};char diagnostic[256];
    uint64_t onlineDeviceCount=0;
    @autoreleasepool {
        CHECK(argc == 1);
        id<MTLDevice> device = MTLCreateSystemDefaultDevice();
        CHECK(device != nil);
        if (!device) return 2;
        CHECK(!mine_host_metal_live_objects(live,6,diagnostic,sizeof(diagnostic)));
        onlineDeviceCount=live[0];

        /* 1. Fresh buffer reports NotEnqueued, then Enqueued after -enqueue. */
        id<MTLCommandQueue> queue = [device newCommandQueue];
        CHECK(queue != nil);
        MTLCommandBuffer *fresh = [queue commandBuffer];
        CHECK(fresh != nil);
        CHECK(fresh.status == MTLCommandBufferStatusNotEnqueued);
        CHECK(!fresh.isCommitted);
        [fresh enqueue];
        CHECK(fresh.status == MTLCommandBufferStatusEnqueued);
        CHECK(!fresh.isCommitted);

        /* 2. An empty committed buffer reaches Completed with no error. */
        __block unsigned completedCalls = 0, scheduledCalls = 0;
        __block MTLCommandBufferStatus observedInHandler = MTLCommandBufferStatusNotEnqueued;
        [fresh addScheduledHandler:^(MTLCommandBuffer *buffer) {
            scheduledCalls++;
            (void)buffer;
        }];
        [fresh addCompletedHandler:^(MTLCommandBuffer *buffer) {
            completedCalls++;
            observedInHandler = buffer.status;
        }];
        [fresh commit];
        CHECK(fresh.isCommitted);
        [fresh waitUntilCompleted];
        CHECK(fresh.error == nil);
        CHECK(fresh.status == MTLCommandBufferStatusCompleted);
        CHECK(scheduledCalls == 1 && completedCalls == 1);
        CHECK(observedInHandler == MTLCommandBufferStatusCompleted);
        fprintf(stdout, "{\"case\":\"empty_buffer_lifecycle\",\"status\":%lu,"
                        "\"scheduled_handlers\":%u,\"completed_handlers\":%u}\n",
                (unsigned long)fresh.status, scheduledCalls, completedCalls);

        /* 3. An impossible draw records a real backend/validation error. The
         * buffer must report MTLCommandBufferStatusError, carry the Metal
         * command-buffer error domain, and still run completion handlers. */
        MTLTextureDescriptor *descriptor =
            [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm
                                                              width:8 height:8 mipmapped:NO];
        descriptor.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
        descriptor.resourceOptions = MTLResourceStorageModePrivate | MTLResourceHazardTrackingModeTracked;
        CHECK(descriptor.storageMode == MTLStorageModePrivate);
        CHECK(descriptor.hazardTrackingMode == MTLHazardTrackingModeTracked);
        MTLTextureDescriptor *copy = [descriptor copy];
        copy.storageMode = MTLStorageModeManaged;
        copy.cpuCacheMode = MTLCPUCacheModeWriteCombined;
        CHECK(copy.resourceOptions == (MTLResourceStorageModeManaged | MTLResourceCPUCacheModeWriteCombined |
                                       MTLResourceHazardTrackingModeTracked));
        CHECK(descriptor.storageMode == MTLStorageModePrivate);
        [copy release];
        MTLTexture *target = [device newTextureWithDescriptor:descriptor];
        CHECK(target != nil && target.resourceOptions == descriptor.resourceOptions);
        MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
        pass.colorAttachments[0].texture = target;
        pass.colorAttachments[0].loadAction = MTLLoadActionClear;
        pass.colorAttachments[0].storeAction = MTLStoreActionStore;

        MTLCommandBuffer *failing = [queue commandBuffer];
        MTLBlitCommandEncoder *blit = [failing blitCommandEncoder];
        CHECK(blit != nil);
        /* Invalid encoder arguments raise and leave the error on the buffer. */
        BOOL rejected = NO;
        @try {
            [blit copyFromBuffer:nil sourceOffset:0 sourceBytesPerRow:16 sourceBytesPerImage:16
                      sourceSize:MTLSizeMake(4, 4, 1) toTexture:nil destinationSlice:1
                    destinationLevel:0 destinationOrigin:MTLOriginMake(0, 0, 0)];
        } @catch (NSException *exception) {
            rejected = [exception.name isEqualToString:NSInvalidArgumentException];
        }
        CHECK(rejected);
        [blit endEncoding];
        __block unsigned failedCompletions = 0;
        [failing addCompletedHandler:^(MTLCommandBuffer *buffer) {
            failedCompletions++;
            (void)buffer;
        }];
        CHECK(failing.error != nil);
        CHECK(failing.error.domain == MTLCommandBufferErrorDomain ||
              [failing.error.domain isEqualToString:MTLCommandBufferErrorDomain]);
        [failing commit];
        [failing waitUntilCompleted];
        CHECK(failing.status == MTLCommandBufferStatusError);
        CHECK(failing.status != MTLCommandBufferStatusCompleted);
        CHECK(failedCompletions == 1);
        fprintf(stdout, "{\"case\":\"failed_buffer_error\",\"status\":%lu,\"domain\":\"%s\","
                        "\"code\":%ld,\"completed_handlers\":%u}\n",
                (unsigned long)failing.status, failing.error.domain.UTF8String,
                (long)failing.error.code, failedCompletions);

        /* 4. A successful draw/render pass still reports Completed. */
        MTLCommandBuffer *drawing = [queue commandBuffer];
        MTLRenderCommandEncoder *encoder = [drawing renderCommandEncoderWithDescriptor:pass];
        CHECK(encoder != nil);
        [encoder endEncoding];
        [drawing commit];
        [drawing waitUntilCompleted];
        CHECK(drawing.error == nil);
        CHECK(drawing.status == MTLCommandBufferStatusCompleted);
        mine_gfx_stats completedStats={0}, repeatedStats={0};
        CHECK([(id)device mineGetGraphicsStats:&completedStats]);
        for(unsigned i=0;i<8;++i) {
            [drawing waitUntilCompleted];
            CHECK(drawing.status == MTLCommandBufferStatusCompleted && drawing.error == nil);
        }
        __block unsigned lateCompletions=0;
        [drawing addCompletedHandler:^(MTLCommandBuffer *buffer) {
            ++lateCompletions;
            [buffer waitUntilCompleted];
            CHECK(buffer.status == MTLCommandBufferStatusCompleted);
        }];
        CHECK(lateCompletions == 1);
        CHECK([(id)device mineGetGraphicsStats:&repeatedStats]);
        CHECK(repeatedStats.fence_waits == completedStats.fence_waits);
        fprintf(stdout,"{\"case\":\"completed_repeated_wait\",\"repeat_count\":9,\"fence_waits_added\":%llu}\n",
                (unsigned long long)(repeatedStats.fence_waits-completedStats.fence_waits));
        fprintf(stdout, "{\"case\":\"render_pass_completed\",\"status\":%lu}\n",
                (unsigned long)drawing.status);

        /* Two render passes retain distinct leaves inside one command buffer. */
        MTLCommandBuffer *sequence=[queue commandBuffer];
        for(unsigned i=0;i<2;++i) {
            encoder=[sequence renderCommandEncoderWithDescriptor:pass];
            CHECK(encoder!=nil);[encoder endEncoding];
        }
        mine_gfx_stats sequenceStart={0};
        CHECK([(id)device mineGetGraphicsStats:&sequenceStart]);
        [sequence commit];[sequence waitUntilCompleted];
        CHECK(sequence.error == nil && sequence.status == MTLCommandBufferStatusCompleted);
        CHECK([(id)device mineGetGraphicsStats:&completedStats]);
        CHECK(completedStats.queue_submits-sequenceStart.queue_submits == 1);
        for(unsigned i=0;i<8;++i)[sequence waitUntilCompleted];
        CHECK([(id)device mineGetGraphicsStats:&repeatedStats]);
        CHECK(repeatedStats.fence_waits == completedStats.fence_waits);
        CHECK(repeatedStats.validation_errors == 0);
        fprintf(stdout,"{\"case\":\"compound_repeated_wait\",\"repeat_count\":8,\"fence_waits_added\":%llu}\n",
                (unsigned long long)(repeatedStats.fence_waits-completedStats.fence_waits));

        checkCompoundTransfers(device, queue, pass, descriptor);
        checkDeferredQueue(device, queue, pass);
        [target release];
        [queue release];
        [device release];
    }
    // Metal retains the canonical device while its physical adapter is online.
    // Everything allocated by the command tests must still retire.
    BOOL retired=NO;
    for(unsigned retry=0;retry<200;++retry) {
        CHECK(!mine_host_metal_live_objects(live,6,diagnostic,sizeof(diagnostic)));
        retired=live[0]==onlineDeviceCount;
        for(unsigned i=1;i<6;++i)if(live[i])retired=NO;
        if(retired)break;
        usleep(5000);
    }
    CHECK(retired);
    fprintf(stdout,"{\"case\":\"retirement\",\"live\":[%llu,%llu,%llu,%llu,%llu,%llu]}\n",
        live[0],live[1],live[2],live[3],live[4],live[5]);
    fprintf(stdout,"{\"checks\":%u,\"failures\":%u}\n",checks,failures);
    return failures ? 1 : 0;
}
