/* SPDX-License-Identifier: MIT -- snapshots come from the active capture connection. */
#import "MineAVScreenCaptureInternal.h"
#import "MineAVStillImageInternal.h"
#import <CoreImage/CoreImage.h>
#import <ImageIO/ImageIO.h>
#include <Block.h>
#include <dispatch/dispatch.h>
typedef void (^StillHandler)(CMSampleBufferRef,NSError *);
static NSError *stillError(NSString *description) {
    return [NSError errorWithDomain:AVFoundationErrorDomain code:-11800 userInfo:@{NSLocalizedDescriptionKey:description}];
}
CGImageRef MineCaptureCopyFrameImage(CVPixelBufferRef pixel) {
    if (!pixel) return NULL;
    CIImage *image=[CIImage imageWithCVPixelBuffer:pixel];
    return image ? [[CIContext contextWithOptions:nil] createCGImage:image fromRect:image.extent] : NULL;
}
NSData *MineCaptureJPEGData(CVPixelBufferRef pixel, NSNumber *quality) {
    CGImageRef cg=MineCaptureCopyFrameImage(pixel);
    if (!cg) return nil;
    NSMutableData *bytes=[NSMutableData data];
    CGImageDestinationRef dest=CGImageDestinationCreateWithData((CFMutableDataRef)bytes,CFSTR("public.jpeg"),1,NULL);
    NSDictionary *options=quality ? @{(id)kCGImageDestinationLossyCompressionQuality:quality} : nil;
    if(dest)CGImageDestinationAddImage(dest,cg,(CFDictionaryRef)options);
    BOOL encoded=dest && CGImageDestinationFinalize(dest);
    if(dest)CFRelease(dest);
    CGImageRelease(cg);
    return encoded && bytes.length ? bytes : nil;
}
static CMSampleBufferRef jpegSample(CMSampleBufferRef sample) {
    CVPixelBufferRef pixel=CMSampleBufferGetImageBuffer(sample);
    NSData *bytes=MineCaptureJPEGData(pixel,nil);
    if (!bytes) return NULL;
    size_t w=CVPixelBufferGetWidth(pixel),h=CVPixelBufferGetHeight(pixel),length=bytes.length;
    CMBlockBufferRef block=NULL;CMFormatDescriptionRef format=NULL;CMSampleBufferRef result=NULL;
    CMSampleTimingInfo timing={CMSampleBufferGetDuration(sample),CMSampleBufferGetPresentationTimeStamp(sample),CMSampleBufferGetDecodeTimeStamp(sample)};
    OSStatus status=CMBlockBufferCreateWithMemoryBlock(NULL,NULL,length,NULL,NULL,0,length,0,&block);
    if(!status)status=CMBlockBufferReplaceDataBytes(bytes.bytes,block,0,length);
    if(!status)status=CMVideoFormatDescriptionCreate(NULL,'jpeg',w,h,NULL,&format);
    if(!status)CMSampleBufferCreateReady(NULL,block,format,1,1,&timing,1,&length,&result);
    if(format)CFRelease(format);if(block)CFRelease(block);
    return result;
}
@implementation AVCaptureStillImageOutput {
    StillHandler _handler;
    BOOL _encoding;
}
- (instancetype)init {
    if((self=[super init]))_outputSettings=[@{AVVideoCodecKey:AVVideoCodecJPEG} copy];
    return self;
}
- (NSArray *)mineMediaTypes { return @[AVMediaTypeVideo]; }
- (NSArray *)availableImageDataCodecTypes { return @[AVVideoCodecJPEG]; }
- (NSArray *)availableImageDataCVPixelFormatTypes { return @[@(kCVPixelFormatType_32BGRA),@(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)]; }
- (BOOL)isCapturingStillImage { @synchronized(self){return _handler || _encoding;} }
- (void)captureStillImageAsynchronouslyFromConnection:(AVCaptureConnection *)connection completionHandler:(StillHandler)completion {
    if(!completion)return;
    NSError *error=nil;
    @synchronized(self) {
        if(_handler || _encoding)error=stillError(@"A still-image capture is already pending.");
        else if(!connection || connection!=[self connectionWithMediaType:AVMediaTypeVideo] || !connection.isActive)
            error=stillError(@"The video capture connection is inactive.");
        else _handler=Block_copy(completion);
    }
    if(error)dispatch_async(dispatch_get_global_queue(0,0),^{completion(NULL,error);});
}
- (BOOL)mineDeliver:(CMSampleBufferRef)sample {
    StillHandler work;NSDictionary *settings;
    @synchronized(self){if(!_handler || !CMSampleBufferGetImageBuffer(sample))return YES;
        work=_handler;_handler=nil;_encoding=YES;settings=[_outputSettings copy];}
    CFRetain(sample);
    dispatch_async(dispatch_get_global_queue(0,0),^{@autoreleasepool{
        CMSampleBufferRef result=NULL;
        @try {
            id requested=settings[(id)kCVPixelBufferPixelFormatTypeKey],codec=settings[AVVideoCodecKey];
            if(requested && !codec && [requested unsignedIntValue]==CVPixelBufferGetPixelFormatType(CMSampleBufferGetImageBuffer(sample)))
                result=(CMSampleBufferRef)CFRetain(sample);
            else if(!requested && (!codec || [codec isEqual:AVVideoCodecJPEG]))result=jpegSample(sample);
            @synchronized(self){_encoding=NO;}
            work(result,result?nil:stillError(@"The requested still-image encoding could not be produced."));
        } @finally {if(result)CFRelease(result);CFRelease(sample);}
    }});
    [settings release];Block_release(work);return YES;
}
- (void)mineStopDelivery {
    StillHandler work;
    @synchronized(self){work=_handler;_handler=nil;}
    if(work){dispatch_async(dispatch_get_global_queue(0,0),^{work(NULL,stillError(@"Capture stopped before the next frame."));});Block_release(work);}
}
+ (NSData *)jpegStillImageNSDataRepresentation:(CMSampleBufferRef)sample {
    if(!sample || CMFormatDescriptionGetMediaSubType(CMSampleBufferGetFormatDescription(sample))!='jpeg')return nil;
    CMBlockBufferRef block=CMSampleBufferGetDataBuffer(sample);size_t length=block?CMBlockBufferGetDataLength(block):0;
    if(!length)return nil;
    NSMutableData *data=[NSMutableData dataWithLength:length];
    return data && !CMBlockBufferCopyDataBytes(block,0,length,data.mutableBytes)?data:nil;
}
- (void)dealloc { if(_handler)Block_release(_handler);[_outputSettings release];[super dealloc]; }
@end
