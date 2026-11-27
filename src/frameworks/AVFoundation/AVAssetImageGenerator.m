/* SPDX-License-Identifier: MIT -- timed H.264 SDR image extraction over the common reader. */
#import <AVFoundation/AVFoundation.h>
#import <dispatch/dispatch.h>
#import "../CoreGraphics/MineImageInternal.h"
#include <mine/asset_reader_abi.h>
#include <fcntl.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

NSString * const AVAssetImageGeneratorApertureModeEncodedPixels=@"encodedPixels";
NSString * const AVAssetImageGeneratorApertureModeCleanAperture=@"cleanAperture";
NSString * const AVAssetImageGeneratorApertureModeProductionAperture=@"productionAperture";

static NSError *imageError(NSInteger code,NSString *message) {
    return [NSError errorWithDomain:AVFoundationErrorDomain code:code userInfo:@{NSLocalizedDescriptionKey:message}];
}
static BOOL imageTime(CMTime time,BOOL tolerance,mine_reader_time *value) {
    *value=(mine_reader_time){0};
    if(tolerance && (time.flags&kCMTimeFlags_PositiveInfinity))return YES;
    if(!CMTIME_IS_VALID(time) || time.flags&kCMTimeFlags_ImpliedValueFlagsMask ||
       time.timescale<=0 || time.value<0 || time.epoch)return NO;
    *value=(mine_reader_time){time.value,time.timescale,1};return YES;
}
@implementation AVAssetImageGenerator {
    AVAsset *_asset;
    uint64_t _generation;
}
@synthesize asset=_asset;
+ (instancetype)assetImageGeneratorWithAsset:(AVAsset *)asset { return [[[self alloc]initWithAsset:asset]autorelease]; }
- (instancetype)initWithAsset:(AVAsset *)asset {
    if(!(self=[super init]))return nil;
    if(![asset isKindOfClass:AVURLAsset.class]){[self release];return nil;}
    _asset=[asset retain];_requestedTimeToleranceBefore=kCMTimePositiveInfinity;_requestedTimeToleranceAfter=kCMTimePositiveInfinity;
    return self;
}
- (CGImageRef)copyCGImageAtTime:(CMTime)time actualTime:(CMTime *)actualTime error:(NSError **)error {
    if(error)*error=nil;if(actualTime)*actualTime=kCMTimeInvalid;
    mine_reader_image_request request={0};
    if(!imageTime(time,NO,&request.time) || !imageTime(_requestedTimeToleranceBefore,YES,&request.before) ||
       !imageTime(_requestedTimeToleranceAfter,YES,&request.after) || !isfinite(_maximumSize.width) ||
       !isfinite(_maximumSize.height) || _maximumSize.width<0 || _maximumSize.height<0) {
        if(error)*error=imageError(-11800,@"The requested image time, tolerance or size is invalid.");return NULL;
    }
    if(_videoComposition || (_apertureMode && ![_apertureMode isEqual:AVAssetImageGeneratorApertureModeEncodedPixels])) {
        if(error)*error=imageError(-11838,@"This image request requires a composition or aperture transform that is unavailable.");return NULL;
    }
    request.maximum_width=_maximumSize.width>0?(uint32_t)fmax(1,fmin(_maximumSize.width,16384)):0;
    request.maximum_height=_maximumSize.height>0?(uint32_t)fmax(1,fmin(_maximumSize.height,16384)):0;
    request.preferred_transform=_appliesPreferredTrackTransform;
    AVURLAsset *asset=(id)_asset;int fd=open(asset.URL.fileSystemRepresentation,O_RDONLY|O_CLOEXEC|O_NONBLOCK);
    if(fd<0){if(error)*error=imageError(-11800,@"The image source asset could not be opened.");return NULL;}
    mine_reader_track *tracks=NULL;uint32_t count=0;int32_t stream=-1;
    int32_t status=mine_host_asset_reader_probe(fd,&tracks,&count);
    if(!status)for(uint32_t i=0;i<count;++i)if(tracks[i].media_type=='vide'){stream=tracks[i].index;break;}
    free(tracks);
    mine_reader_bitmap bitmap={0};mine_reader_time actual={0};
    if(!status && stream>=0)status=mine_host_asset_reader_image_at(fd,stream,&request,&bitmap,&actual);
    else if(!status)status=MINE_READER_UNSUPPORTED;
    close(fd);
    if(status) {
        if(error)*error=imageError(status==MINE_READER_END?-11832:status==MINE_READER_UNSUPPORTED?-11838:-11800,
            status==MINE_READER_END?@"No image falls within the requested time tolerances.":@"The asset image could not be generated.");
        return NULL;
    }
    CGImageRef result=mine_cgimage_from_bitmap(bitmap.pixels,bitmap.width,bitmap.height);
    if(result && actualTime)*actualTime=CMTimeMake(actual.value,actual.scale);
    if(!result && error)*error=imageError(-11800,@"The image snapshot could not be allocated.");
    return result;
}
- (void)generateCGImagesAsynchronouslyForTimes:(NSArray<NSValue *> *)times
    completionHandler:(void (^)(CMTime,CGImageRef,CMTime,AVAssetImageGeneratorResult,NSError *))handler {
    if(!handler || !times)return;
    if(![times isKindOfClass:NSArray.class])
        @throw [NSException exceptionWithName:NSInvalidArgumentException reason:@"Image request times must be an array." userInfo:nil];
    NSArray *requests=[times copy];uint64_t generation;@synchronized(self){generation=_generation;}
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT,0),^{@autoreleasepool{
        for(id value in requests) {
            CMTime time=kCMTimeInvalid,actual=kCMTimeInvalid;NSError *error=nil;CGImageRef image=NULL;
            BOOL valid=[value isKindOfClass:NSValue.class] && !strcmp([value objCType],@encode(CMTime));
            if(valid)[value getValue:&time];
            BOOL cancelled;@synchronized(self){cancelled=_generation!=generation;}
            if(!cancelled) {
                if(valid) {
                    image=[self copyCGImageAtTime:time actualTime:&actual error:&error];
                }else error=imageError(-11800,@"An image request contains an invalid media time.");
            }
            @synchronized(self){cancelled=_generation!=generation;}
            if(cancelled) {
                CGImageRelease(image);image=NULL;actual=kCMTimeInvalid;
                error=imageError(-11847,@"The image generation request was cancelled.");
            }
            handler(time,image,actual,cancelled?AVAssetImageGeneratorCancelled:image?AVAssetImageGeneratorSucceeded:AVAssetImageGeneratorFailed,error);
            CGImageRelease(image);
        }
    }[requests release];});
}
- (void)cancelAllCGImageGeneration { @synchronized(self){++_generation;} }
- (void)dealloc { [_asset release];[_apertureMode release];[_videoComposition release];[super dealloc]; }
@end
