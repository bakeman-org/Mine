/* SPDX-License-Identifier: MIT -- pull video output preserves decoded pixel ownership and sample timing. */
#import "MineAVPlayer.h"
@implementation AVPlayerItemOutput {__weak AVPlayerItem *_item;}
- (AVPlayerItem *)mineItem{@synchronized(self){return [[_item retain]autorelease];}}
- (void)mineAttach:(AVPlayerItem *)item{@synchronized(self){_item=item;}}
- (void)mineMediaChanged:(BOOL)flushed{}
- (CMTime)itemTimeForHostTime:(CFTimeInterval)t{AVPlayerItem *item=[self mineItem];return item?[item mineTimeAtHost:t]:kCMTimeInvalid;}
- (CMTime)itemTimeForMachAbsoluteTime:(int64_t)t{return t>=0?[self itemTimeForHostTime:minePlayerHostSeconds(t)]:kCMTimeInvalid;}
- (CMTime)itemTimeForCVTimeStamp:(CVTimeStamp)t{return t.flags&kCVTimeStampHostTimeValid?[self itemTimeForHostTime:minePlayerHostSeconds(t.hostTime)]:kCMTimeInvalid;}
@end

@implementation AVPlayerItemVideoOutput {
    NSDictionary *_settings; AVAssetReader *_reader; AVAssetReaderOutput *_output;
    CMSampleBufferRef _current,_next;CMTime _acquired,_requested;
    __weak id<AVPlayerItemOutputPullDelegate> _delegate;dispatch_queue_t _queue;
    BOOL _notify,_automaticSurface,_softwareOnly;double _advance;NSUInteger _generation;
}
- (instancetype)init{return [self initWithPixelBufferAttributes:nil];}
- (instancetype)initWithOutputSettings:(NSDictionary *)settings{return [self initWithPixelBufferAttributes:settings];}
- (instancetype)initWithPixelBufferAttributes:(NSDictionary *)attrs{
    if(attrs && ![attrs isKindOfClass:NSDictionary.class]){[self release];return nil;}
    if((self=[super init])){
        _settings=[attrs copy];_acquired=_requested=kCMTimeInvalid;
    }
    return self;
}
- (id)delegate{@synchronized(self){return [[_delegate retain]autorelease];}}
- (dispatch_queue_t)delegateQueue{@synchronized(self){return _queue;}}
- (void)setDelegate:(id<AVPlayerItemOutputPullDelegate>)delegate queue:(dispatch_queue_t)queue{
    @synchronized(self){
        if(queue)dispatch_retain(queue);if(_queue)dispatch_release(_queue);
        _queue=queue;_delegate=delegate;_generation++;
    }
}
- (void)mineReleaseFrames{
    [_reader cancelReading];[_reader release];_reader=nil;[_output release];_output=nil;_automaticSurface=NO;
    if(_current)CFRelease(_current);if(_next)CFRelease(_next);_current=_next=NULL;_acquired=_requested=kCMTimeInvalid;
}
- (void)mineAttach:(AVPlayerItem *)item{
    @synchronized(self){[super mineAttach:item];[self mineReleaseFrames];_softwareOnly=NO;++_generation;}
}
- (BOOL)mineOpenForItem:(AVPlayerItem *)item{
    NSArray *video=[item.asset tracksWithMediaType:AVMediaTypeVideo];if(!video.count)return NO;
    AVVideoComposition *composition=item.videoComposition;
    NSMutableDictionary *settings=[NSMutableDictionary dictionaryWithDictionary:_settings?:@{}];
    if(!settings[(id)kCVPixelBufferPixelFormatTypeKey])
        settings[(id)kCVPixelBufferPixelFormatTypeKey]=@(composition?kCVPixelFormatType_32BGRA:kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange);
    BOOL optionalHardware=!_softwareOnly && !composition && !settings[(id)kCVPixelBufferMetalCompatibilityKey] &&
        ![settings[(id)kCVPixelBufferOpenGLCompatibilityKey]boolValue] &&
        [settings[(id)kCVPixelBufferPixelFormatTypeKey]unsignedIntValue]==kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange;
    if(optionalHardware){
        settings[(id)kCVPixelBufferMetalCompatibilityKey]=@YES;
        if([self mineStartReaderForItem:item tracks:video composition:nil settings:settings]){_automaticSurface=YES;return YES;}
        [_reader cancelReading];[_reader release];_reader=nil;[_output release];_output=nil;
        [settings removeObjectForKey:(id)kCVPixelBufferMetalCompatibilityKey];
    }
    return [self mineStartReaderForItem:item tracks:video composition:composition settings:settings];
}
- (BOOL)mineStartReaderForItem:(AVPlayerItem *)item tracks:(NSArray *)video composition:(AVVideoComposition *)composition settings:(NSDictionary *)settings{
    _reader=[[AVAssetReader alloc]initWithAsset:item.asset error:nil];
    if(composition){
        AVAssetReaderVideoCompositionOutput *out=[[AVAssetReaderVideoCompositionOutput alloc]initWithVideoTracks:video videoSettings:settings];
        out.videoComposition=composition;_output=out;
    }else _output=[[AVAssetReaderTrackOutput alloc]initWithTrack:video.firstObject outputSettings:settings];
    if(!_reader || !_output || ![_reader canAddOutput:_output])return NO;
    [_reader addOutput:_output];return [_reader startReading];
}
- (CMSampleBufferRef)mineFrameAtTime:(CMTime)t{
    AVPlayerItem *item=[self mineItem];
    if(!item || !minePlayerValidTime(t) || t.value<0 || CMTimeCompare(t,item.duration)>=0)return NULL;
    if(minePlayerValidTime(_requested) && CMTimeCompare(t,_requested)<0)
        [self mineReleaseFrames];
retry:
    _requested=t;
    if(!_reader && ![self mineOpenForItem:item])return NULL;
    while(_reader.status==AVAssetReaderStatusReading || _next) {
        if(!_next)_next=[_output copyNextSampleBuffer];
        if(!_next || CMTimeCompare(CMSampleBufferGetPresentationTimeStamp(_next),t)>0)break;
        if(_current)CFRelease(_current);_current=_next;_next=NULL;
    }
    if(_automaticSurface && _reader.status==AVAssetReaderStatusFailed){
        _softwareOnly=YES;[self mineReleaseFrames];goto retry;
    }
    if(!_current || _reader.status==AVAssetReaderStatusFailed)return NULL;
    CMTime start=CMSampleBufferGetPresentationTimeStamp(_current),length=CMSampleBufferGetDuration(_current);
    return minePlayerValidTime(length) && length.value>0 && !CMTimeRangeContainsTime(CMTimeRangeMake(start,length),t)?NULL:_current;
}
- (BOOL)hasNewPixelBufferForItemTime:(CMTime)t{
    @synchronized(self){CMSampleBufferRef s=[self mineFrameAtTime:t];return s && (!minePlayerValidTime(_acquired)||CMTimeCompare(_acquired,CMSampleBufferGetPresentationTimeStamp(s)));}
}
- (CVPixelBufferRef)copyPixelBufferForItemTime:(CMTime)t itemTimeForDisplay:(CMTime *)display{
    @synchronized(self){
        if(display)*display=kCMTimeInvalid;
        CMSampleBufferRef s=[self mineFrameAtTime:t];if(!s)return NULL;
        CVPixelBufferRef pixel=(CVPixelBufferRef)CMSampleBufferGetImageBuffer(s);
        if(pixel){_acquired=CMSampleBufferGetPresentationTimeStamp(s);if(display)*display=_acquired;}
        return pixel?CVPixelBufferRetain(pixel):NULL;
    }
}
- (void)mineScheduleChange{
    @synchronized(self){
        AVPlayerItem *item=[self mineItem];id delegate=_delegate;
        if(!_notify || !item || !delegate || ![delegate respondsToSelector:@selector(outputMediaDataWillChange:)])return;
        CMTime t=[item currentTime];double delay=0;
        if(![self hasNewPixelBufferForItemTime:t]){
            if(!_next || [item mineRate]<=0)return;
            double distance=CMTimeGetSeconds(CMTimeSubtract(CMSampleBufferGetPresentationTimeStamp(_next),t))/[item mineRate];
            delay=fmax(0,distance-_advance);if(!isfinite(delay) || delay>(double)INT64_MAX/1e9)return;
        }
        _notify=NO;NSUInteger generation=_generation;dispatch_queue_t queue=_queue?:dispatch_get_main_queue();
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(delay*1e9)),queue,^{
            id target=nil;@synchronized(self){if(generation==_generation)target=[_delegate retain];}
            if(target){[target outputMediaDataWillChange:self];[target release];}
        });
    }
}
- (void)requestNotificationOfMediaDataChangeWithAdvanceInterval:(NSTimeInterval)interval{
    if(!isfinite(interval) || interval<0)return;
    @synchronized(self){_notify=YES;_advance=interval;}
    [self mineScheduleChange];
}
- (void)mineMediaChanged:(BOOL)flushed{
    if(flushed)@synchronized(self){
        [self mineReleaseFrames];NSUInteger generation=++_generation;id delegate=_delegate;
        if([delegate respondsToSelector:@selector(outputSequenceWasFlushed:)]){
            dispatch_async(_queue?:dispatch_get_main_queue(),^{
                id target=nil;@synchronized(self){if(generation==_generation)target=[_delegate retain];}
                if(target){[target outputSequenceWasFlushed:self];[target release];}
            });
        }
    }
    [self mineScheduleChange];
}
- (void)dealloc{[self mineReleaseFrames];[_settings release];if(_queue)dispatch_release(_queue);[super dealloc];}
@end
