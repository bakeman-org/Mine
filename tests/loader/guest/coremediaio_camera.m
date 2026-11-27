// SPDX-License-Identifier: MIT
#import <Foundation/Foundation.h>
#include <CoreMediaIO/CoreMediaIO.h>
#include <CoreVideo/CoreVideo.h>
#include <dispatch/dispatch.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>

#define CHECK(test) do { if (!(test)) { \
    fprintf(stderr, "CMIO camera line %d: %s\n", __LINE__, #test); return 1; \
} } while (0)

static OSStatus property(CMIOObjectID object, CMIOObjectPropertySelector selector,
                         CMIOObjectPropertyScope scope, UInt32 size, void *output) {
    CMIOObjectPropertyAddress address = {selector, scope, kCMIOObjectPropertyElementMain};
    UInt32 used = 0;
    OSStatus status = CMIOObjectGetPropertyData(object, &address, 0, NULL, size, &used, output);
    return !status && size != used ? kCMIOHardwareBadPropertySizeError : status;
}

typedef struct {
    CMIOStreamID stream;
    CMIODeviceID device;
    dispatch_semaphore_t arrived;
    atomic_uint callbacks;
    atomic_bool invalid;
    atomic_bool stopOnArrival;
} Consumer;

static void arrived(CMIOStreamID stream, void *token, void *opaque) {
    Consumer *consumer = opaque;
    if (stream != consumer->stream || !token || !CMSampleBufferGetImageBuffer(token))
        atomic_store_explicit(&consumer->invalid, true, memory_order_relaxed);
    if (atomic_exchange_explicit(&consumer->stopOnArrival, false, memory_order_relaxed) &&
        CMIODeviceStopStream(consumer->device, stream))
        atomic_store_explicit(&consumer->invalid, true, memory_order_relaxed);
    atomic_fetch_add_explicit(&consumer->callbacks, 1, memory_order_relaxed);
    dispatch_semaphore_signal(consumer->arrived);
}

static BOOL sampleMatches(CVPixelBufferRef image, unsigned width, unsigned height,
                          OSType pixelFormat, unsigned *marker) {
    if (!image || CVPixelBufferGetWidth(image) != width || CVPixelBufferGetHeight(image) != height ||
        CVPixelBufferGetPixelFormatType(image) != pixelFormat ||
        CVPixelBufferLockBaseAddress(image, kCVPixelBufferLock_ReadOnly)) return NO;
    const uint8_t *data = CVPixelBufferGetBaseAddress(image);
    const size_t stride = CVPixelBufferGetBytesPerRow(image);
    BOOL valid = NO;
    if (data) {
        const uint8_t *left = data + stride * (height - 1);
        if (pixelFormat == kCVPixelFormatType_32BGRA) {
            const uint8_t *right = left + (width / 2) * 4;
            *marker = left[0];
            valid = left[0] >= 30 && left[0] < 90 && left[1] == 70 && left[2] == 110 &&
                left[3] == 255 && right[0] == left[0] + 110 &&
                right[1] == 180 && right[2] == 220 && right[3] == 255;
        } else {
            const uint8_t *right = left + (width / 4) * 4;
            *marker = left[1];
            valid = left[0] == 90 && left[1] >= 40 && left[1] < 100 &&
                left[2] == 110 && left[3] == left[1] && right[0] == 130 &&
                right[1] == left[1] + 110 && right[2] == 150 && right[3] == right[1];
        }
    }
    CVPixelBufferUnlockBaseAddress(image, kCVPixelBufferLock_ReadOnly);
    return valid;
}

static int readCamera(NSString *fixture, unsigned width, unsigned height, OSType pixelFormat) {
    const CMIOObjectPropertyScope global = kCMIOObjectPropertyScopeGlobal;
    CMIOObjectPropertyAddress list = {kCMIOHardwarePropertyDevices, global, kCMIOObjectPropertyElementMain};
    UInt32 size = 0;
    CHECK(!CMIOObjectGetPropertyDataSize(kCMIOObjectSystemObject, &list, 0, NULL, &size));
    CHECK(size && size % sizeof(CMIODeviceID) == 0);
    CMIODeviceID *devices = malloc(size);
    CHECK(devices && !property(kCMIOObjectSystemObject, list.mSelector, global, size, devices));
    CMIODeviceID target = kCMIOObjectUnknown;
    for (UInt32 index = 0; index < size / sizeof(*devices); ++index) {
        CFStringRef uid = NULL;
        CHECK(!property(devices[index], kCMIODevicePropertyDeviceUID, global, sizeof(uid), &uid));
        if ([(NSString *)uid isEqual:fixture]) target = devices[index];
        CFRelease(uid);
    }
    free(devices);
    CHECK(target != kCMIOObjectUnknown);

    CMIOStreamID stream = kCMIOObjectUnknown;
    list = (CMIOObjectPropertyAddress){kCMIODevicePropertyStreams, kCMIODevicePropertyScopeOutput,
                                     kCMIOObjectPropertyElementMain};
    CHECK(!CMIOObjectGetPropertyDataSize(target, &list, 0, NULL, &size) && size == 0);
    CHECK(!property(target, list.mSelector, kCMIODevicePropertyScopeInput, sizeof(stream), &stream) && stream);
    UInt32 value = 0;
    CHECK(!property(stream, kCMIOObjectPropertyOwner, global, sizeof(value), &value) && value == target);
    CHECK(!property(stream, kCMIOObjectPropertyClass, global, sizeof(value), &value) && value == kCMIOStreamClassID);
    CHECK(!property(stream, kCMIOStreamPropertyDirection, global, sizeof(value), &value) && value == 1);
    CMFormatDescriptionRef format = NULL;
    CHECK(!property(stream, kCMIOStreamPropertyFormatDescription, global, sizeof(format), &format));
    CMVideoDimensions dimensions = CMVideoFormatDescriptionGetDimensions(format);
    CHECK(dimensions.width == width && dimensions.height == height);
    CHECK(CMFormatDescriptionGetMediaSubType(format) == pixelFormat);
    CFRelease(format);
    CHECK(CMIODeviceStartStream(kCMIOObjectSystemObject, stream) == kCMIOHardwareBadDeviceError);

    Consumer consumer = {.stream = stream, .device = target, .arrived = dispatch_semaphore_create(0)};
    CMSimpleQueueRef queue = NULL;
    CHECK(!CMIOStreamCopyBufferQueue(stream, arrived, &consumer, &queue) && queue);
    for (unsigned run = 0; run < 2; ++run) {
        CHECK(!CMIODeviceStartStream(target, stream));
        CHECK(!property(target, kCMIODevicePropertyDeviceIsRunning, global, sizeof(value), &value) && value == 1);
        CHECK(!dispatch_semaphore_wait(consumer.arrived, dispatch_time(DISPATCH_TIME_NOW, 3000000000LL)));
        for (unsigned wait = 0; CMSimpleQueueGetCount(queue) < CMSimpleQueueGetCapacity(queue) && wait < 50; ++wait)
            [NSThread sleepForTimeInterval:.02];
        CHECK(CMSimpleQueueGetCount(queue) == CMSimpleQueueGetCapacity(queue));
        unsigned firstMarker = 0;
        BOOL changing = NO;
        CMTime last = kCMTimeInvalid;
        unsigned frame = 0;
        for (unsigned attempt = 0; frame < 8 && attempt < 16; ++attempt) {
            CMSampleBufferRef sample = NULL;
            for (unsigned wait = 0; !sample && wait < 50; ++wait) {
                sample = (CMSampleBufferRef)CMSimpleQueueDequeue(queue);
                if (!sample) [NSThread sleepForTimeInterval:.02];
            }
            CHECK(sample && CMSampleBufferDataIsReady(sample));
            CVPixelBufferRef image = CMSampleBufferGetImageBuffer(sample);
            CHECK(CMVideoFormatDescriptionMatchesImageBuffer(CMSampleBufferGetFormatDescription(sample), image));
            CMTime pts = CMSampleBufferGetPresentationTimeStamp(sample);
            CHECK(CMTIME_IS_NUMERIC(pts) && (!CMTIME_IS_VALID(last) || CMTimeCompare(pts, last) > 0));
            last = pts;
            unsigned marker = 0;
            BOOL patterned = sampleMatches(image, width, height, pixelFormat, &marker);
            // Some loopback drivers queue cleared buffers on STREAMON before
            // the producer submits the first real image to the new stream.
            if (!patterned && !frame) { CFRelease(sample); continue; }
            CHECK(patterned);
            if (frame == 0) firstMarker = marker;
            else if (marker != firstMarker) changing = YES;
            CFRelease(sample);
            ++frame;
        }
        CHECK(frame == 8 && changing && !atomic_load_explicit(&consumer.invalid, memory_order_relaxed));
        CHECK(!CMIODeviceStopStream(target, stream));
        CHECK(!property(target, kCMIODevicePropertyDeviceIsRunning, global, sizeof(value), &value) && value == 0);
        unsigned callbackCount = atomic_load_explicit(&consumer.callbacks, memory_order_relaxed);
        CHECK(callbackCount >= 8 * (run + 1));
        [NSThread sleepForTimeInterval:.09];
        CHECK(atomic_load_explicit(&consumer.callbacks, memory_order_relaxed) == callbackCount);
        const void *pending;
        while ((pending = CMSimpleQueueDequeue(queue))) CFRelease(pending);
    }
    while (!dispatch_semaphore_wait(consumer.arrived, DISPATCH_TIME_NOW)) {}
    atomic_store_explicit(&consumer.stopOnArrival, true, memory_order_relaxed);
    CHECK(!CMIODeviceStartStream(target, stream));
    CHECK(!dispatch_semaphore_wait(consumer.arrived, dispatch_time(DISPATCH_TIME_NOW, 3000000000LL)));
    CHECK(!property(target, kCMIODevicePropertyDeviceIsRunning, global, sizeof(value), &value) && value == 0);
    CHECK(!atomic_load_explicit(&consumer.invalid, memory_order_relaxed));
    CHECK(!CMIODeviceStopStream(target, stream));
    CFTypeRef last = (CFTypeRef)CMSimpleQueueDequeue(queue);
    CHECK(last && !CMSimpleQueueGetCount(queue));
    CFRelease(last);
    CMSimpleQueueRef same = NULL;
    CHECK(!CMIOStreamCopyBufferQueue(stream, NULL, NULL, &same) && same == queue);
    CFRelease(same);
    CFRelease(queue);
    dispatch_release(consumer.arrived);
    return 0;
}

int main(int argc, char **argv) {
    if (argc != 5) return 2;
    @autoreleasepool {
        OSType format = argv[4][0] == 'b' ? kCVPixelFormatType_32BGRA : kCVPixelFormatType_422YpCbCr8;
        int result = readCamera([NSString stringWithUTF8String:argv[1]],
                                (unsigned)atoi(argv[2]), (unsigned)atoi(argv[3]), format);
        if (!result) puts("CMIO V4L2 stream samples, queue, callback, timestamps and stop/restart passed");
        return result;
    }
}
