// SPDX-License-Identifier: MIT
#import <AVFoundation/AVFoundation.h>
#import "avcapture_fixture.h"
#include <dispatch/dispatch.h>
#include <stdio.h>
#include <stdlib.h>

#define CHECK(test) do { if (!(test)) { \
    fprintf(stderr, "AVCapture camera line %d: %s\n", __LINE__, #test); return 1; \
} } while (0)

static char queueIdentity;
static BOOL waitFor(dispatch_semaphore_t event) {
    return dispatch_semaphore_wait(event,dispatch_time(DISPATCH_TIME_NOW,4000000000LL))==0;
}

@interface CameraProbe : NSObject <AVCaptureVideoDataOutputSampleBufferDelegate> {
@public
    AVCaptureSession *session;
    AVCaptureDeviceInput *input;
    dispatch_semaphore_t started,stopped,failed,ready;
    unsigned width,height,frames,first,lastMarker,attempts;
    OSType format;
    BOOL invalid,changed,stopOnFrame,signalled;
    CMTime lastPTS,minimum;
    CMSampleBufferRef retained;
}
@end

@implementation CameraProbe
- (instancetype)init {
    if ((self=[super init])) {
        started=dispatch_semaphore_create(0);stopped=dispatch_semaphore_create(0);
        failed=dispatch_semaphore_create(0);ready=dispatch_semaphore_create(0);
    }
    return self;
}
- (void)startNotice:(NSNotification *)notice { (void)notice;dispatch_semaphore_signal(started); }
- (void)stopNotice:(NSNotification *)notice { (void)notice;dispatch_semaphore_signal(stopped); }
- (void)errorNotice:(NSNotification *)notice {
    if ([notice.userInfo[AVCaptureSessionErrorKey] isKindOfClass:NSError.class])
        dispatch_semaphore_signal(failed);
}
- (void)captureOutput:(AVCaptureOutput *)output didOutputSampleBuffer:(CMSampleBufferRef)sample
       fromConnection:(AVCaptureConnection *)connection {
    if (signalled) return;
    CMTime pts=CMSampleBufferGetPresentationTimeStamp(sample);
    CVPixelBufferRef image=CMSampleBufferGetImageBuffer(sample);
    unsigned marker=0;
    if (dispatch_get_specific(&queueIdentity)!=&queueIdentity || connection.output!=output ||
        connection.inputPorts.firstObject.input!=input || !connection.active ||
        !CMSampleBufferDataIsReady(sample) || !CMTIME_IS_NUMERIC(pts) ||
        !CMVideoFormatDescriptionMatchesImageBuffer(CMSampleBufferGetFormatDescription(sample),image)) {
        invalid=YES;
    } else if (!fixturePixel(image,width,height,format,&marker)) {
        // The loopback can publish cleared memory on initial STREAMON.
        invalid=frames!=0 || ++attempts>8;
    } else {
        if (frames && (CMTimeCompare(pts,lastPTS)<=0 ||
            (CMTIME_IS_VALID(minimum) && CMTimeCompare(CMTimeSubtract(pts,lastPTS),minimum)<0)))
            invalid=YES;
        if (!frames) {
            first=marker;
            if (!retained) retained=(CMSampleBufferRef)CFRetain(sample);
        } else if (marker!=first) {
            changed=YES;
        }
        lastPTS=pts;lastMarker=marker;++frames;
    }
    if (invalid || frames>=8) {
        signalled=YES;
        if (stopOnFrame) [session stopRunning];
        dispatch_semaphore_signal(ready);
    }
}
- (void)dealloc {
    if (retained) CFRelease(retained);
    dispatch_release(started);dispatch_release(stopped);dispatch_release(failed);dispatch_release(ready);
    [super dealloc];
}
@end

static int camera(NSString *node,unsigned width,unsigned height,OSType format) {
    AVCaptureDevice *device=nil;
    for (AVCaptureDevice *candidate in [AVCaptureDevice devicesWithMediaType:AVMediaTypeVideo])
        if ([candidate.uniqueID isEqual:node]) {device=candidate;break;}
    CHECK(device);
    NSError *error=nil;
    AVCaptureDeviceInput *input=[AVCaptureDeviceInput deviceInputWithDevice:device error:&error];
    CHECK(input && !error && input.ports.count==1 &&
          [input.ports.firstObject.mediaType isEqual:AVMediaTypeVideo]);

    AVCaptureSession *session=[[[AVCaptureSession alloc] init] autorelease];
    AVCaptureVideoDataOutput *output=[[[AVCaptureVideoDataOutput alloc] init] autorelease];
    CHECK([session canAddOutput:output]);[session addOutput:output];
    CHECK([session canAddInput:input]);[session addInput:input];
    AVCaptureConnection *connection=[output connectionWithMediaType:AVMediaTypeVideo];
    CHECK(connection && connection.inputPorts.firstObject.input==input && !connection.active);
    AVCaptureAudioDataOutput *unconnectedAudio=[[[AVCaptureAudioDataOutput alloc] init] autorelease];
    CHECK([session canAddOutput:unconnectedAudio]);
    [session addOutput:unconnectedAudio];
    CHECK(unconnectedAudio.connections.count==0);
    [session removeOutput:unconnectedAudio];
    CHECK([output.availableVideoCVPixelFormatTypes isEqual:@[@(format)]]);
    CHECK([session canSetSessionPreset:AVCaptureSessionPresetHigh]);
    CHECK([session canSetSessionPreset:AVCaptureSessionPreset640x480]==(width==640 && height==480));

    CameraProbe *probe=[[[CameraProbe alloc] init] autorelease];
    probe->input=input;probe->session=session;probe->width=width;probe->height=height;probe->format=format;
    NSNotificationCenter *center=NSNotificationCenter.defaultCenter;
    [center addObserver:probe selector:@selector(startNotice:) name:AVCaptureSessionDidStartRunningNotification object:session];
    [center addObserver:probe selector:@selector(stopNotice:) name:AVCaptureSessionDidStopRunningNotification object:session];
    [center addObserver:probe selector:@selector(errorNotice:) name:AVCaptureSessionRuntimeErrorNotification object:session];
    dispatch_queue_t queue=dispatch_queue_create("camera regression sample callback",DISPATCH_QUEUE_SERIAL);
    dispatch_queue_set_specific(queue,&queueIdentity,&queueIdentity,NULL);
    [output setSampleBufferDelegate:probe queue:queue];

    output.videoSettings=@{(id)kCVPixelBufferPixelFormatTypeKey:@(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)};
    [session startRunning];
    CHECK(!session.running && waitFor(probe->failed));
    CHECK(dispatch_semaphore_wait(probe->started,DISPATCH_TIME_NOW)!=0);
    CHECK(dispatch_semaphore_wait(probe->ready,DISPATCH_TIME_NOW)!=0);

    output.videoSettings=@{(id)kCVPixelBufferPixelFormatTypeKey:@(format),
                           (id)kCVPixelBufferWidthKey:@(width),(id)kCVPixelBufferHeightKey:@(height)};
    [session startRunning];
    CHECK(session.running && waitFor(probe->started) && waitFor(probe->ready));
    [session stopRunning];
    CHECK(waitFor(probe->stopped) && !session.running && !connection.active);
    dispatch_sync(queue,^{});
    CHECK(!probe->invalid && probe->changed && probe->frames==8 && probe->retained);
    unsigned marker=0,retainedMarker=0;
    CHECK(fixturePixel(CMSampleBufferGetImageBuffer(probe->retained),width,height,format,&retainedMarker));
    CHECK(retainedMarker==probe->first);

    [session removeInput:input];[session removeOutput:output];
    CHECK([session canAddInput:input]);[session addInput:input];
    CHECK([session canAddOutput:output]);[session addOutput:output];
    connection=[output connectionWithMediaType:AVMediaTypeVideo];
    CHECK(connection && connection.inputPorts.firstObject.input==input);
    output.videoSettings=nil;
    output.minFrameDuration=CMTimeMake(1,15);
    probe->minimum=output.minFrameDuration;
    probe->frames=probe->attempts=0;probe->changed=probe->signalled=NO;probe->stopOnFrame=YES;
    [session startRunning];
    CHECK(waitFor(probe->started) && waitFor(probe->ready));
    CHECK(waitFor(probe->stopped) && !session.running && !connection.active);
    dispatch_sync(queue,^{});
    CHECK(!probe->invalid && probe->changed && probe->frames==8);
    CHECK(fixturePixel(CMSampleBufferGetImageBuffer(probe->retained),width,height,format,&marker));
    CHECK(marker==retainedMarker);
    CHECK(dispatch_semaphore_wait(probe->failed,DISPATCH_TIME_NOW)!=0);

    [output setSampleBufferDelegate:nil queue:NULL];
    dispatch_release(queue);
    [session removeOutput:output];
    AVCaptureVideoPreviewLayer *preview=[AVCaptureVideoPreviewLayer layerWithSession:session];
    CHECK(preview.connection && preview.connection.inputPorts.firstObject.input==input);
    CHECK(session.outputs.count==0 && !preview.previewing);
    preview.bounds=CGRectMake(0,0,width,height);
    [preview layoutIfNeeded];
    [session startRunning];
    CHECK(session.running && waitFor(probe->started));
    AVSampleBufferDisplayLayer *display=(id)preview.sublayers.firstObject;
    NSDate *deadline=[NSDate dateWithTimeIntervalSinceNow:4];
    while (!preview.previewing && !display.error && deadline.timeIntervalSinceNow>0)
        [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:.02]];
    CHECK(preview.previewing && !display.error);
    [session stopRunning];
    CHECK(waitFor(probe->stopped) && !preview.previewing && !preview.connection.active);
    CHECK(dispatch_semaphore_wait(probe->failed,DISPATCH_TIME_NOW)!=0);
    [center removeObserver:probe];
    return 0;
}

int main(int argc,char **argv) {
    if (argc!=5) return 2;
    @autoreleasepool {
        OSType format=argv[4][0]=='y'?kCVPixelFormatType_422YpCbCr8:kCVPixelFormatType_32BGRA;
        int status=camera([NSString stringWithUTF8String:argv[1]],
                          (unsigned)atoi(argv[2]),(unsigned)atoi(argv[3]),format);
        if (!status) puts("AVCaptureSession delivered real camera samples, serial delegate, reentrant stop and preview-only capture");
        return status;
    }
}
