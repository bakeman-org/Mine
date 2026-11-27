/* SPDX-License-Identifier: MIT -- timed multi-track BGRA composition using the common file reader. */
#import "MineAVVideoComposition.h"
#import "MineAVCompositionInternal.h"
#import <CoreGraphics/CGBitmapContext.h>
#import <CoreGraphics/CGDataProvider.h>
#include <math.h>
#import <mine/asset_export_abi.h>
#import <mine/media_private.h>
#import <mine/pixel_abi.h>
#include <stdlib.h>
#include <string.h>

static NSError *videoError(NSInteger code,NSString *description) {
    return [NSError errorWithDomain:AVFoundationErrorDomain code:code userInfo:@{NSLocalizedDescriptionKey:description}];
}
static BOOL numeric(CMTime t) {
    return CMTIME_IS_VALID(t) && !(t.flags&kCMTimeFlags_ImpliedValueFlagsMask) && t.timescale>0 && t.epoch==0;
}
static void releaseLockedPixel(void *info,const void *data,size_t size) {
    CVPixelBufferRef buffer=(CVPixelBufferRef)info;
    CVPixelBufferUnlockBaseAddress(buffer,kCVPixelBufferLock_ReadOnly);
    CVPixelBufferRelease(buffer);
}
static CGImageRef imageForPixelBuffer(CVPixelBufferRef pixel) {
    if(!pixel || CVPixelBufferLockBaseAddress(pixel,kCVPixelBufferLock_ReadOnly))return NULL;
    size_t width=CVPixelBufferGetWidth(pixel),height=CVPixelBufferGetHeight(pixel),stride=CVPixelBufferGetBytesPerRow(pixel);
    const void *base=CVPixelBufferGetBaseAddress(pixel);
    CGDataProviderRef provider=NULL;
    if(base && width && height && width<=SIZE_MAX/4 && stride>=width*4 && height<=SIZE_MAX/stride) {
        provider=CGDataProviderCreateWithData(pixel,base,height*stride,releaseLockedPixel);
    }
    if(!provider){CVPixelBufferUnlockBaseAddress(pixel,kCVPixelBufferLock_ReadOnly);return NULL;}
    CVPixelBufferRetain(pixel);
    CGColorSpaceRef space=CGColorSpaceCreateDeviceRGB();
    CGImageRef image=CGImageCreate(width,height,8,32,stride,space,kCGBitmapByteOrder32Little|kCGImageAlphaPremultipliedFirst,
        provider,NULL,true,kCGRenderingIntentDefault);
    CGColorSpaceRelease(space);
    CGDataProviderRelease(provider);
    return image;
}
// Keep a single lookahead per source rather than reopening/decoding the file per output frame.
@interface MineVideoSource : NSObject {
    AVAssetTrack *_track,*_fileTrack; NSArray *_segments;
    AVAssetReader *_reader; AVAssetReaderTrackOutput *_output;
    MineVideoSource *_hardwareSource;BOOL _surface;
    CMSampleBufferRef _current,_next;CGImageRef _image;CMTime _lastTime;
}
- (instancetype)initWithTrack:(AVAssetTrack *)track;
- (CGImageRef)imageAtTime:(CMTime)t error:(NSError **)error;
- (CVPixelBufferRef)hwAtTime:(CMTime)t;
@end
@implementation MineVideoSource
- (instancetype)initWithTrack:(AVAssetTrack *)track {
    if((self=[super init])){
        _track=[track retain];_lastTime=kCMTimeInvalid;
        if([track isKindOfClass:AVCompositionTrack.class])_segments=[[(AVCompositionTrack *)track segments] copy];
    }
    return self;
}
- (void)resetFile {
    [_reader cancelReading];[_reader release];_reader=nil;[_output release];_output=nil;
    [_fileTrack release];_fileTrack=nil;if(_current)CFRelease(_current);_current=NULL;
    if(_next)CFRelease(_next);_next=NULL;if(_image)CGImageRelease(_image);_image=NULL;_lastTime=kCMTimeInvalid;
}
- (BOOL)openTrack:(AVAssetTrack *)file error:(NSError **)error {
    [self resetFile];_fileTrack=[file retain];_reader=[[AVAssetReader alloc]initWithAsset:file.asset error:error];
    NSDictionary *settings=_surface?@{(id)kCVPixelBufferPixelFormatTypeKey:@(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange),
        (id)kCVPixelBufferMetalCompatibilityKey:@YES}:@{(id)kCVPixelBufferPixelFormatTypeKey:@(kCVPixelFormatType_32BGRA)};
    _output=[[AVAssetReaderTrackOutput alloc]initWithTrack:file outputSettings:settings];
    if(!_reader || ![_reader canAddOutput:_output]){
        if(error && !*error)*error=videoError(-11838,@"The requested video track cannot supply BGRA frames.");
        return NO;
    }
    [_reader addOutput:_output];
    if(![_reader startReading]){if(error)*error=_reader.error;return NO;}
    return YES;
}
- (CVPixelBufferRef)pixelAtTime:(CMTime)t error:(NSError **)error {
    if(error)*error=nil;
    AVAssetTrack *file=_track;
    if(_segments) {
        file=nil;
        for(AVCompositionTrackSegment *s in _segments){
            if(!CMTimeRangeContainsTime(s.timeMapping.target,t))continue;
            if(s.empty)return NULL;
            file=s.mineSourceTrack;t=CMTimeMapTimeFromRangeToRange(t,s.timeMapping.target,s.timeMapping.source);
            break;
        }
        if(!file)return NULL;
    }
    if(!CMTimeRangeContainsTime(file.timeRange,t))return NULL;
    if(file!=_fileTrack || (numeric(_lastTime)&&CMTimeCompare(t,_lastTime)<0)){
        if(![self openTrack:file error:error])return NULL;
    }
    _lastTime=t;
    while(_reader.status==AVAssetReaderStatusReading || _next) {
        if(!_next)_next=[_output copyNextSampleBuffer];
        if(!_next || CMTimeCompare(CMSampleBufferGetPresentationTimeStamp(_next),t)>0)break;
        if(_current)CFRelease(_current);_current=_next;_next=NULL;
        if(_image)CGImageRelease(_image);_image=NULL;
    }
    if(_reader.status==AVAssetReaderStatusFailed){if(error)*error=_reader.error;return NULL;}
    if(!_current)return NULL;
    CMTimeRange span=CMTimeRangeMake(CMSampleBufferGetPresentationTimeStamp(_current),CMSampleBufferGetDuration(_current));
    if(numeric(span.duration) && span.duration.value>0 && !CMTimeRangeContainsTime(span,t))return NULL;
    return (CVPixelBufferRef)CMSampleBufferGetImageBuffer(_current);
}
- (CVPixelBufferRef)hwAtTime:(CMTime)t {
    if(!_hardwareSource){_hardwareSource=[[MineVideoSource alloc]initWithTrack:_track];_hardwareSource->_surface=YES;}
    return [_hardwareSource pixelAtTime:t error:NULL];
}
- (CGImageRef)imageAtTime:(CMTime)t error:(NSError **)error {
    CVPixelBufferRef pixel=[self pixelAtTime:t error:error];
    if(!pixel)return NULL;
    if(!_image) {
        _image=imageForPixelBuffer(pixel);
        if(!_image && error)*error=videoError(-11800,@"Unable to allocate the video frame image.");
    }
    return _image;
}
- (void)dealloc{[self resetFile];[_hardwareSource release];[_track release];[_segments release];[super dealloc];}
@end

static BOOL integerRect(CGRect rect) {
    return isfinite(rect.origin.x) && isfinite(rect.origin.y) && isfinite(rect.size.width) && isfinite(rect.size.height) &&
        rect.origin.x==floor(rect.origin.x) && rect.origin.y==floor(rect.origin.y) &&
        rect.size.width==floor(rect.size.width) && rect.size.height==floor(rect.size.height);
}
static BOOL regionFor(CGAffineTransform transform,CGRect crop,double scale,CGSize source,CGSize output,mine_asset_video_region *r) {
    double ax=transform.a*scale,ay=transform.d*scale,tx=transform.tx*scale,ty=transform.ty*scale;
    if(transform.b || transform.c || !(ax>0 && ay>0) || !isfinite(ax) || !isfinite(ay) || !isfinite(tx) || !isfinite(ty))return NO;
    CGRect frame=CGRectMake(0,0,source.width,source.height);
    if(!CGRectIsNull(crop))frame=CGRectIntersection(frame,crop);
    CGRect visible=CGRectMake(-tx/ax,-ty/ay,output.width/ax,output.height/ay);
    frame=CGRectIntersection(frame,visible);
    if(CGRectIsEmpty(frame) || !integerRect(frame))return NO;
    CGRect target=CGRectMake(frame.origin.x*ax+tx,frame.origin.y*ay+ty,frame.size.width*ax,frame.size.height*ay);
    if(!integerRect(target) || target.origin.x<0 || target.origin.y<0 || CGRectGetMaxX(target)>output.width || CGRectGetMaxY(target)>output.height)return NO;
    *r=(mine_asset_video_region){.sx=frame.origin.x,.sy=frame.origin.y,.sw=frame.size.width,.sh=frame.size.height,
        .dx=target.origin.x,.dy=target.origin.y,.dw=target.size.width,.dh=target.size.height};
    return !((r->sx|r->sy|r->dx|r->dy|r->sw|r->sh|r->dw|r->dh)&1);
}
static CVPixelBufferRef nv12FromBGRA(CVPixelBufferRef bgra,size_t width,size_t height) {
    CVPixelBufferRef nv12=NULL;
    if(CVPixelBufferCreate(NULL,width,height,kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,NULL,&nv12))return NULL;
    if(CVPixelBufferLockBaseAddress(bgra,kCVPixelBufferLock_ReadOnly)){CVPixelBufferRelease(nv12);return NULL;}
    int status=CVPixelBufferLockBaseAddress(nv12,0);
    if(!status) {
        status=mine_host_asset_export_bgra_nv12(CVPixelBufferGetBaseAddress(bgra),CVPixelBufferGetBytesPerRow(bgra),
            CVPixelBufferGetBaseAddressOfPlane(nv12,0),CVPixelBufferGetBytesPerRowOfPlane(nv12,0),
            CVPixelBufferGetBaseAddressOfPlane(nv12,1),CVPixelBufferGetBytesPerRowOfPlane(nv12,1),width,height);
        CVPixelBufferUnlockBaseAddress(nv12,0);
    }
    CVPixelBufferUnlockBaseAddress(bgra,kCVPixelBufferLock_ReadOnly);
    if(status){CVPixelBufferRelease(nv12);return NULL;}
    return nv12;
}

@implementation MineAVVideoReader {
    AVVideoComposition *_composition;NSDictionary *_sources;CMTime _duration,_cursor;
    void *_gpu;BOOL _nv12,_gpuUnavailable;
    NSArray *_ranges;NSUInteger _rangeIndex;size_t _width,_height;NSError *_error;
}
- (NSError *)error{return _error;}
- (instancetype)initWithComposition:(AVVideoComposition *)composition tracks:(NSArray<AVAssetTrack *> *)tracks nv12:(BOOL)nv12 error:(NSError **)error {
    if(error)*error=nil;if(!(self=[super init]))return nil;
    _nv12=nv12;
    for(id instruction in composition.instructions)
        if(![instruction isKindOfClass:AVVideoCompositionInstruction.class])goto invalid;
    _composition=[composition copy];
    CGSize size=_composition.renderSize;
    double scale=_composition.renderScale;
    double width=round(size.width*scale),height=round(size.height*scale);
    if(!numeric(_composition.frameDuration) || _composition.frameDuration.value<=0 || !isfinite(scale) || scale<=0 || scale>1 ||
       !(width>=1 && height>=1 && width<=16384 && height<=16384) || !tracks.count)goto invalid;
    _width=width;_height=height;if(_nv12 && ((_width|_height)&1))goto invalid;
    AVAsset *asset=tracks.firstObject.asset;_duration=asset.duration;
    if(!numeric(_duration) || _duration.value<0)goto invalid;
    NSMutableDictionary *source=[NSMutableDictionary dictionaryWithCapacity:tracks.count];
    for(AVAssetTrack *track in tracks){
        if(track.asset!=asset || track.trackID==kCMPersistentTrackID_Invalid || source[@(track.trackID)])goto invalid;
        source[@(track.trackID)]=[[[MineVideoSource alloc]initWithTrack:track]autorelease];
    }
    _sources=[source copy];
    CMTime prior=kCMTimeZero;
    for(id candidate in _composition.instructions){
        AVVideoCompositionInstruction *instruction=candidate;CMTimeRange r=instruction.timeRange;
        if(!numeric(r.start) || !numeric(r.duration) || r.duration.value<=0 || CMTimeCompare(r.start,prior)<0)goto invalid;
        prior=CMTimeRangeGetEnd(r);if(!numeric(prior))goto invalid;
        for(AVVideoCompositionLayerInstruction *layer in instruction.layerInstructions)if(!source[@(layer.trackID)])goto invalid;
    }
    return self;
invalid:
    if(error)*error=videoError(-11838,@"Invalid render size, frame cadence, track, or built-in video composition instruction.");
    [self release];return nil;
}
- (BOOL)setTimeRanges:(NSArray<NSValue *> *)ranges error:(NSError **)error {
    if(error)*error=nil;NSMutableArray *list=[NSMutableArray array];
    for(NSValue *v in ranges){
        if(![v isKindOfClass:NSValue.class] || strcmp(v.objCType,@encode(CMTimeRange)))goto invalid;
        CMTimeRange r=v.CMTimeRangeValue;if(!numeric(r.start)||r.start.value<0)goto invalid;
        if(r.duration.flags&kCMTimeFlags_PositiveInfinity)r.duration=CMTimeSubtract(_duration,r.start);
        else if(!numeric(r.duration)||r.duration.value<0)goto invalid;
        CMTime end=CMTimeRangeGetEnd(r);
        if(!numeric(end))goto invalid;
        if(CMTimeCompare(end,_duration)>0)r.duration=CMTimeSubtract(_duration,r.start);
        if(r.duration.value>0)[list addObject:[NSValue valueWithCMTimeRange:r]];
    }
    [_ranges release];_ranges=[list copy];_rangeIndex=0;_cursor=_ranges.count?[_ranges[0] CMTimeRangeValue].start:kCMTimeInvalid;
    [_error release];_error=nil;return YES;
invalid:
    if(error)*error=videoError(-11800,@"Invalid composition reader time range.");return NO;
}
- (CVPixelBufferRef)tryRenderRegion:(AVVideoCompositionInstruction *)instruction at:(CMTime)t {
    if(!_nv12 || instruction.layerInstructions.count!=1 || instruction.backgroundColor)return NULL;
    AVVideoCompositionLayerInstruction *layer=instruction.layerInstructions.firstObject;
    CGAffineTransform transform;CGFloat opacity;CGRect crop;
    [layer mineEvaluateTime:t transform:&transform opacity:&opacity crop:&crop];
    if(opacity!=1 || transform.b || transform.c || transform.a<=0 || transform.d<=0)return NULL;
    if(_gpuUnavailable && (transform.a!=1 || transform.d!=1 || transform.tx || transform.ty || !CGRectIsNull(crop) || _composition.renderScale!=1))return NULL;
    CVPixelBufferRef pixel=[_sources[@(layer.trackID)] hwAtTime:t];
    if(!pixel)return NULL;
    CGSize source=CGSizeMake(CVPixelBufferGetWidth(pixel),CVPixelBufferGetHeight(pixel));
    mine_asset_video_region region;
    if(!regionFor(transform,crop,_composition.renderScale,source,CGSizeMake(_width,_height),&region))return NULL;
    region.frame=mine_cv_surface_decode_frame(CVPixelBufferGetIOSurface(pixel));if(!region.frame)return NULL;
    mine_decode_image rendered={0};
    int status=mine_host_asset_export_gpu_region(&_gpu,_width,_height,&region,&rendered);
    if(status){_gpuUnavailable=YES;return NULL;}
    CFDictionaryRef attachments=CVBufferCopyAttachments(pixel,kCVAttachmentMode_ShouldPropagate);
    CVPixelBufferRef result=mine_cv_pixel_from_decode_image(&rendered,attachments);
    CFRelease(attachments);
    if(!result)mine_decode_image_release(rendered.frame);
    return result;
}
- (CMSampleBufferRef)copyNextSampleBuffer {
    if(_error || _rangeIndex>=_ranges.count)return NULL;
    CMTime t=_cursor;CMTimeRange span=[_ranges[_rangeIndex] CMTimeRangeValue];
    AVVideoCompositionInstruction *instruction=nil;
    for(AVVideoCompositionInstruction *i in _composition.instructions)if(CMTimeRangeContainsTime(i.timeRange,t)){instruction=i;break;}
    if(!instruction){_error=[videoError(-11838,@"The output time is outside the video instructions.")retain];return NULL;}
    CVPixelBufferRef image=NULL;CGContextRef context=NULL;CMSampleBufferRef sample=NULL;
    image=[self tryRenderRegion:instruction at:t];
    if(!image) {
        if(CVPixelBufferCreate(NULL,_width,_height,kCVPixelFormatType_32BGRA,NULL,&image) || !image)goto allocation;
        if(CVPixelBufferLockBaseAddress(image,0))goto allocation;
        CGColorSpaceRef space=CGColorSpaceCreateDeviceRGB();
        context=CGBitmapContextCreate(CVPixelBufferGetBaseAddress(image),_width,_height,8,CVPixelBufferGetBytesPerRow(image),space,kCGBitmapByteOrder32Little|kCGImageAlphaPremultipliedFirst);
        CGColorSpaceRelease(space);
        if(!context){CVPixelBufferUnlockBaseAddress(image,0);goto allocation;}
        @try {
            if(instruction.backgroundColor)CGContextSetFillColorWithColor(context,instruction.backgroundColor);
            else CGContextSetRGBFillColor(context,0,0,0,1);
            CGContextFillRect(context,CGRectMake(0,0,_width,_height));
            CGContextTranslateCTM(context,0,_height);CGContextScaleCTM(context,_composition.renderScale,-_composition.renderScale);
            for(NSUInteger i=instruction.layerInstructions.count;i>0;i--){
                AVVideoCompositionLayerInstruction *layer=instruction.layerInstructions[i-1];
                CGAffineTransform transform;CGFloat opacity;CGRect crop;[layer mineEvaluateTime:t transform:&transform opacity:&opacity crop:&crop];
                if(opacity<=0)continue;
                NSError *failure=nil;CGImageRef source=[_sources[@(layer.trackID)] imageAtTime:t error:&failure];
                if(failure){_error=[failure retain];break;}
                if(!source)continue;
                CGFloat w=CGImageGetWidth(source),h=CGImageGetHeight(source);
                CGContextSaveGState(context);CGContextConcatCTM(context,transform);
                if(!CGRectIsNull(crop))CGContextClipToRect(context,crop);
                CGContextSetAlpha(context,opacity);CGContextTranslateCTM(context,0,h);CGContextScaleCTM(context,1,-1);
                CGContextDrawImage(context,CGRectMake(0,0,w,h),source);CGContextRestoreGState(context);
            }
        } @catch(id exception) {
            _error=[videoError(-11800,[exception description])retain];
        } @finally {CGContextRelease(context);CVPixelBufferUnlockBaseAddress(image,0);}
        if(_error){CVPixelBufferRelease(image);return NULL;}
        if(_nv12){CVPixelBufferRef output=nv12FromBGRA(image,_width,_height);CVPixelBufferRelease(image);image=output;if(!image)goto allocation;}
    }
    CMTime end=CMTimeRangeGetEnd(span);
    CMTime next=CMTimeAdd(t,_composition.frameDuration);
    if(!numeric(next)||CMTimeCompare(next,t)<=0){CVPixelBufferRelease(image);_error=[videoError(-11800,@"Composition frame time overflow.")retain];return NULL;}
    if(CMTimeCompare(next,end)>0)next=end;
    CMSampleTimingInfo timing={CMTimeSubtract(next,t),t,kCMTimeInvalid};CMVideoFormatDescriptionRef format=NULL;
    OSStatus status=CMVideoFormatDescriptionCreateForImageBuffer(NULL,image,&format);
    if(!status)status=CMSampleBufferCreateReadyWithImageBuffer(NULL,image,format,&timing,&sample);
    if(format)CFRelease(format);if(status)goto allocation;
    CVPixelBufferRelease(image);
    if(CMTimeCompare(next,end)==0){++_rangeIndex;_cursor=_rangeIndex<_ranges.count?[_ranges[_rangeIndex] CMTimeRangeValue].start:kCMTimeInvalid;}
    else _cursor=next;
    return sample;
allocation:
    if(image)CVPixelBufferRelease(image);_error=[videoError(-11800,@"Unable to allocate the composited video frame.")retain];return NULL;
}
- (void)dealloc{mine_host_asset_export_gpu_close(_gpu);[_composition release];[_sources release];[_ranges release];[_error release];[super dealloc];}
@end
