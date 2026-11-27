/* SPDX-License-Identifier: MIT */
#import <AVFoundation/AVFoundation.h>
#include <mine/capture_abi.h>
#include <objc/runtime.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define CHECK(test) do { if (!(test)) { \
    fprintf(stderr,"AVCapture preview line %d: %s\n",__LINE__,#test); return 1; \
} } while (0)

@interface AVCaptureInputPort (Fixture)
- (instancetype)mineInitWithInput:(AVCaptureInput *)input mediaType:(AVMediaType)type;
@end
@interface AVCaptureSession (Fixture)
- (void)mineDeliverToPreviews:(CMSampleBufferRef)sample;
- (void)mineStopPreviews;
@end

// Supply camera format and frames without opening a host video node.
@interface FixtureCameraInput : AVCaptureDeviceInput {
    NSArray *_fixturePorts;
}
- (instancetype)initForFixture;
@end
@implementation FixtureCameraInput
- (instancetype)initForFixture {
    IMP baseInit=class_getMethodImplementation(AVCaptureInput.class,@selector(init));
    if ((self=((id (*)(id,SEL))baseInit)(self,@selector(init)))) {
        AVCaptureInputPort *port=[[AVCaptureInputPort alloc] mineInitWithInput:self mediaType:AVMediaTypeVideo];
        _fixturePorts=[[NSArray alloc] initWithObjects:&port count:1];
        [port release];
    }
    return self;
}
- (NSArray *)ports { return _fixturePorts; }
- (NSString *)mineVideoIdentifier { return @"packed fixture camera"; }
- (int32_t)mineProbeVideo:(mine_capture_video_format *)format {
    *format=(mine_capture_video_format){.pixel_format=kCVPixelFormatType_422YpCbCr8,.width=3,.height=2};
    return MINE_CAPTURE_OK;
}
- (void)dealloc { [_fixturePorts release];[super dealloc]; }
@end

@interface FixtureSession : AVCaptureSession
@property BOOL delivering;
@end
@implementation FixtureSession
- (BOOL)isRunning { return self.delivering; }
@end

static void freeFrame(void *context,const void *bytes) { (void)context;free((void *)bytes); }

static CMSampleBufferRef sampleForImage(CVPixelBufferRef pixel) {
    CVBufferSetAttachment(pixel,kCVImageBufferYCbCrMatrixKey,kCVImageBufferYCbCrMatrix_ITU_R_709_2,
                          kCVAttachmentMode_ShouldPropagate);
    CMVideoFormatDescriptionRef format=NULL;
    CMSampleBufferRef sample=NULL;
    CMSampleTimingInfo timing={CMTimeMake(1,30),CMTimeMake(2,30),kCMTimeInvalid};
    if (!CMVideoFormatDescriptionCreateForImageBuffer(NULL,pixel,&format))
        CMSampleBufferCreateReadyWithImageBuffer(NULL,pixel,format,&timing,&sample);
    if (format) CFRelease(format);
    return sample;
}

static CMSampleBufferRef makeFrame(void) {
    // Two padded rows. The third pixel uses the luma of the final macropixel's
    // first pixel, and the fields on the second row carry different chroma.
    static const uint8_t source[2][16]={
        {128,16,128,235, 90,80,170,200, 3,4,5,6,7,8,9,10},
        {170,145,92,64, 128,128,128,0, 10,9,8,7,6,5,4,3}
    };
    uint8_t *storage=malloc(sizeof(source));
    if (!storage) return NULL;
    memcpy(storage,source,sizeof(source));
    CVPixelBufferRef pixel=NULL;
    if (CVPixelBufferCreateWithBytes(NULL,3,2,kCVPixelFormatType_422YpCbCr8,storage,
                                      sizeof(source[0]),freeFrame,NULL,NULL,&pixel)) {
        free(storage);return NULL;
    }
    CMSampleBufferRef sample=sampleForImage(pixel);
    CVPixelBufferRelease(pixel);
    return sample;
}

static BOOL waitForDisplay(AVSampleBufferDisplayLayer *display) {
    NSDate *deadline=[NSDate dateWithTimeIntervalSinceNow:2];
    while (!display.readyForDisplay && !display.error && deadline.timeIntervalSinceNow>0)
        [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:.02]];
    return display.readyForDisplay && display.status==AVQueuedSampleBufferRenderingStatusRendering;
}

static BOOL matchesPixels(CGImageRef image,const uint8_t *expected,size_t count) {
    CFDataRef data=CGDataProviderCopyData(CGImageGetDataProvider(image));
    BOOL matches=data && CFDataGetLength(data)==count && !memcmp(CFDataGetBytePtr(data),expected,count);
    if (data) CFRelease(data);
    return matches;
}

static int checkPreview(void) {
    FixtureSession *session=[[[FixtureSession alloc] init] autorelease];
    FixtureCameraInput *input=[[[FixtureCameraInput alloc] initForFixture] autorelease];
    AVCaptureVideoPreviewLayer *preview=[AVCaptureVideoPreviewLayer layerWithSession:session];
    CHECK(preview && !preview.connection);
    CHECK([session canAddInput:input]);[session addInput:input];
    AVCaptureConnection *connection=preview.connection;
    CHECK(connection && connection.videoPreviewLayer==preview &&
          connection.inputPorts.firstObject.input==input && !connection.active);
    CHECK(session.outputs.count==0 && session.connections.count==1);
    preview.bounds=CGRectMake(0,0,6,6);
    [preview layoutIfNeeded];

    session.delivering=YES;
    CHECK(connection.active && !preview.previewing);
    CMSampleBufferRef sample=makeFrame();
    CHECK(sample);
    [session mineDeliverToPreviews:sample];
    CFRelease(sample);
    AVSampleBufferDisplayLayer *display=(id)preview.sublayers.firstObject;
    CHECK(waitForDisplay(display) && preview.previewing);
    CALayer *videoLayer=display.sublayers.firstObject;
    CGImageRef image=(CGImageRef)videoLayer.contents;
    CHECK(image && CFGetTypeID(image)==CGImageGetTypeID() && CGImageGetWidth(image)==3 && CGImageGetHeight(image)==2);
    CHECK(CGRectEqualToRect(videoLayer.frame,CGRectMake(0,1,6,4)));
    static const uint8_t expected[]={
        0,0,0,255, 255,255,255,255, 0,60,150,255,
        239,160,86,255, 145,66,0,255, 130,130,130,255
    };
    CHECK(matchesPixels(image,expected,sizeof(expected)));

    session.delivering=NO;
    [session mineStopPreviews];
    CHECK(!connection.active && !preview.previewing && !display.readyForDisplay);
    [preview setSessionWithNoConnection:session];
    CHECK(!preview.connection && session.connections.count==0);
    return 0;
}

static int checkNV12(void) {
    static const uint8_t y[3][3]={{16,235,80},{145,64,128},{80,17,200}};
    static const uint8_t uv[2][4]={{128,128,90,170},{170,92,128,128}};
    static const uint8_t expected[2][36]={
        {0,0,0,255, 255,255,255,255, 0,60,150,255,
         150,150,150,255, 56,56,56,255, 50,116,206,255,
         163,85,10,255, 90,11,0,255, 214,214,214,255},
        {16,16,16,255, 235,235,235,255, 9,67,146,255,
         145,145,145,255, 64,64,64,255, 57,115,194,255,
         158,89,23,255, 95,26,0,255, 200,200,200,255}
    };
    for (unsigned full=0;full<2;++full) {
        CVPixelBufferRef pixel=NULL;
        OSType type=full ? kCVPixelFormatType_420YpCbCr8BiPlanarFullRange :
                           kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange;
        CHECK(!CVPixelBufferCreate(NULL,3,3,type,NULL,&pixel));
        CHECK(!CVPixelBufferLockBaseAddress(pixel,0));
        for (unsigned plane=0;plane<2;++plane) {
            uint8_t *base=CVPixelBufferGetBaseAddressOfPlane(pixel,plane);
            size_t stride=CVPixelBufferGetBytesPerRowOfPlane(pixel,plane);
            CHECK(base && stride>(plane ? sizeof(uv[0]) : sizeof(y[0])));
            if (plane) for (unsigned row=0;row<2;++row) memcpy(base+row*stride,uv[row],sizeof(uv[row]));
            else for (unsigned row=0;row<3;++row) memcpy(base+row*stride,y[row],sizeof(y[row]));
        }
        CVPixelBufferUnlockBaseAddress(pixel,0);
        CMSampleBufferRef sample=sampleForImage(pixel);
        CVPixelBufferRelease(pixel);
        CHECK(sample);
        AVSampleBufferDisplayLayer *display=[[[AVSampleBufferDisplayLayer alloc] init] autorelease];
        [display enqueueSampleBuffer:sample];
        CFRelease(sample);
        CHECK(waitForDisplay(display));
        CGImageRef image=(CGImageRef)display.sublayers.firstObject.contents;
        CHECK(image && CFGetTypeID(image)==CGImageGetTypeID() && CGImageGetWidth(image)==3 && CGImageGetHeight(image)==3);
        CHECK(matchesPixels(image,expected[full],sizeof(expected[full])));
    }
    return 0;
}

int main(void) {
    @autoreleasepool {
        int result=checkPreview();
        if (!result) result=checkNV12();
        if (!result) puts("AVCapture 2vuy preview and video/full-range NV12 produced exact BT.709 BGRA");
        return result;
    }
}
