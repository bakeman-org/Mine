/* SPDX-License-Identifier: MIT */
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <dispatch/dispatch.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

#define CHECK(condition) do { if (!(condition)) { \
    fprintf(stderr, "shared event failure at line %d: %s\n", __LINE__, #condition); \
    return 1; \
} } while (0)

static const uint64_t highValue = (UINT64_C(1) << 60) + 19;

static void ready(const char *phase) {
    puts(phase);
    fflush(stdout);
}

static BOOL proceed(void) {
    char byte;
    return read(STDIN_FILENO, &byte, 1) == 1 && byte == 'g';
}

static int produce(id<MTLDevice> device, NSString *path) {
    id<MTLSharedEvent> event = [device newSharedEvent];
    CHECK(event);
    event.label = @"shared frame";
    @autoreleasepool {
        MTLSharedEventHandle *handle = [event newSharedEventHandle];
        CHECK(handle);
        id<MTLSharedEvent> alias = [device newSharedEventWithHandle:handle];
        CHECK(alias && [alias.label isEqualToString:event.label]);
        alias.signaledValue = 1;
        [alias release];
        id<MTLCommandQueue> firstQueue = [device newCommandQueue];
        CHECK(firstQueue);
        MTLCommandBuffer *first = [firstQueue commandBuffer];
        [first encodeSignalEvent:event value:3];
        [first commit];
        [first waitUntilCompleted];
        CHECK(first.status == MTLCommandBufferStatusCompleted);
        [firstQueue release];
        CHECK(event.signaledValue == 3);
        NSError *error = nil;
        NSData *archive = [NSKeyedArchiver archivedDataWithRootObject:handle
                                              requiringSecureCoding:YES error:&error];
        if (!archive) fprintf(stderr, "shared event archive: %s\n", error.localizedDescription.UTF8String);
        [handle release];
        if ([error.localizedDescription isEqualToString:@"device cannot export a shared Metal event timeline"])
            return 77;
        CHECK(archive && !error);
        CHECK([archive writeToFile:path atomically:YES]);
    }

    id<MTLCommandQueue> queue = [device newCommandQueue];
    CHECK(queue);
    MTLCommandBuffer *peer = [queue commandBuffer];
    [peer encodeWaitForEvent:event value:31];
    [peer commit];
    CHECK(peer.status == MTLCommandBufferStatusCommitted);
    ready("archived");
    CHECK(proceed());
    id<MTLCommandQueue> producer = [device newCommandQueue];
    CHECK(producer);
    MTLCommandBuffer *signal = [producer commandBuffer];
    [signal encodeSignalEvent:event value:17];
    [signal commit];
    [signal waitUntilCompleted];
    CHECK(signal.status == MTLCommandBufferStatusCompleted);
    CHECK([event waitUntilSignaledValue:31 timeoutMS:5000]);
    [peer waitUntilCompleted];
    CHECK(peer.status == MTLCommandBufferStatusCompleted && event.signaledValue == 31);

    event.signaledValue = highValue;
    CHECK([event waitUntilSignaledValue:highValue + 1 timeoutMS:5000]);
    [producer release];
    [queue release];
    [event release];
    ready("producer complete");
    return 0;
}

static int consume(id<MTLDevice> device, MTLSharedEventHandle *handle) {
    id<MTLSharedEvent> event = [device newSharedEventWithHandle:handle];
    CHECK(event && [event.label isEqualToString:@"shared frame"]);
    CHECK(event.signaledValue == 3 && ![event waitUntilSignaledValue:17 timeoutMS:4]);
    dispatch_semaphore_t notified = dispatch_semaphore_create(0);
    __block uint64_t notification = 0;
    [event notifyListener:[MTLSharedEventListener sharedListener] atValue:17
        block:^(id<MTLSharedEvent> signaled, uint64_t value) {
            if (signaled == event) notification = value;
            dispatch_semaphore_signal(notified);
        }];
    id<MTLCommandQueue> queue = [device newCommandQueue];
    MTLBuffer *source = [device newBufferWithLength:64 options:MTLResourceStorageModeShared];
    MTLBuffer *target = [device newBufferWithLength:64 options:MTLResourceStorageModeShared];
    CHECK(queue && source && target && source.contents && target.contents);
    memset(source.contents, 0x7b, 64);
    memset(target.contents, 0, 64);
    MTLCommandBuffer *command = [queue commandBuffer];
    [command encodeWaitForEvent:event value:17];
    id<MTLBlitCommandEncoder> blit = [command blitCommandEncoder];
    CHECK(blit);
    [blit copyFromBuffer:source sourceOffset:0 toBuffer:target destinationOffset:0 size:64];
    [blit endEncoding];
    [command encodeSignalEvent:event value:31];
    [command commit];
    CHECK(command.status == MTLCommandBufferStatusCommitted && ((uint8_t *)target.contents)[0] == 0);
    ready("waiting");
    CHECK([event waitUntilSignaledValue:17 timeoutMS:5000]);
    CHECK(!dispatch_semaphore_wait(notified, dispatch_time(DISPATCH_TIME_NOW, 5000000000LL)));
    CHECK(notification >= 17);
    dispatch_release(notified);
    [command waitUntilCompleted];
    CHECK(command.status == MTLCommandBufferStatusCompleted);
    CHECK(!memcmp(source.contents, target.contents, 64));
    CHECK([event waitUntilSignaledValue:highValue timeoutMS:5000]);
    event.signaledValue = 2;
    CHECK(event.signaledValue == highValue);
    MTLCommandBuffer *last = [queue commandBuffer];
    [last encodeSignalEvent:event value:highValue + 1];
    [last commit];
    [last waitUntilCompleted];
    CHECK(last.status == MTLCommandBufferStatusCompleted);

    ready("consumer complete");
    CHECK(proceed()); // The originating process has exited.
    id<MTLSharedEvent> reopened = [device newSharedEventWithHandle:handle];
    CHECK(reopened && reopened.signaledValue == highValue + 1);
    reopened.signaledValue = UINT64_MAX;
    CHECK([event waitUntilSignaledValue:UINT64_MAX timeoutMS:5000]);
    MTLSharedEventHandle *forwarded = [reopened newSharedEventHandle];
    NSError *error = nil;
    NSData *data = [NSKeyedArchiver archivedDataWithRootObject:forwarded
                                           requiringSecureCoding:YES error:&error];
    CHECK(data && !error);
    MTLSharedEventHandle *decoded = [NSKeyedUnarchiver unarchivedObjectOfClass:MTLSharedEventHandle.class
                                                                    fromData:data error:&error];
    id<MTLSharedEvent> received = [device newSharedEventWithHandle:decoded];
    CHECK(received && received.signaledValue == UINT64_MAX);
    [received release];
    [forwarded release];
    [reopened release];
    [event release];
    [target release];
    [source release];
    [queue release];
    ready("import survived source exit");
    return 0;
}

static int dualDevice(void) {
    NSArray<id<MTLDevice>> *devices = MTLCopyAllDevices();
    if (devices.count < 2) return 77;
    id<MTLDevice> a = devices[0], b = devices[1];
    CHECK(a.registryID != b.registryID);
    id<MTLSharedEvent> event = [a newSharedEvent];
    id<MTLCommandQueue> source = [a newCommandQueue], destination = [b newCommandQueue];
    CHECK(event && source && destination);
    MTLBuffer *input = [b newBufferWithLength:64 options:MTLResourceStorageModeShared];
    MTLBuffer *output = [b newBufferWithLength:64 options:MTLResourceStorageModeShared];
    CHECK(input.contents && output.contents);
    memset(input.contents, 0x52, 64);
    memset(output.contents, 0, 64);
    MTLCommandBuffer *consumer = [destination commandBuffer];
    [consumer encodeWaitForEvent:event value:47];
    id<MTLBlitCommandEncoder> copy = [consumer blitCommandEncoder];
    CHECK(copy);
    [copy copyFromBuffer:input sourceOffset:0 toBuffer:output destinationOffset:0 size:64];
    [copy endEncoding];
    [consumer encodeSignalEvent:event value:87];
    [consumer commit];
    CHECK(consumer.status == MTLCommandBufferStatusCommitted && ((uint8_t *)output.contents)[0] == 0);
    MTLCommandBuffer *producer = [source commandBuffer];
    [producer encodeSignalEvent:event value:47];
    [producer commit];
    CHECK([event waitUntilSignaledValue:87 timeoutMS:5000]);
    [producer waitUntilCompleted];
    [consumer waitUntilCompleted];
    CHECK(producer.status == MTLCommandBufferStatusCompleted && consumer.status == producer.status);
    CHECK(!memcmp(input.contents, output.contents, 64));
    printf("one event on %s and %s\n", a.name.UTF8String, b.name.UTF8String);
    [input release];
    [output release];
    [source release];
    [destination release];
    [event release];
    [devices release];
    return 0;
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        CHECK(argc == 3);
        if (!strcmp(argv[1], "dual-device")) return dualDevice();
        NSString *path = [NSString stringWithUTF8String:argv[2]];
        BOOL rejects = !strcmp(argv[1], "invalid");
        id<MTLDevice> device = rejects ? nil : MTLCreateSystemDefaultDevice();
        if (!rejects && !device) return 77;
        if (!strcmp(argv[1], "produce")) return produce(device, path);
        NSError *error = nil;
        NSData *data = [NSData dataWithContentsOfFile:path];
        CHECK(data);
        MTLSharedEventHandle *handle = [NSKeyedUnarchiver unarchivedObjectOfClass:MTLSharedEventHandle.class
                                                                       fromData:data error:&error];
        if (rejects) {
            CHECK(!handle && error);
            return 0;
        }
        if (!handle) fprintf(stderr, "decode event: %s\n", error.localizedDescription.UTF8String);
        CHECK(handle && !error);
        CHECK(!strcmp(argv[1], "consume"));
        return consume(device, handle);
    }
}
