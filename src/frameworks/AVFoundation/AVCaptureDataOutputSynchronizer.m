/* SPDX-License-Identifier: MIT */
#import "MineAVCaptureSynchronizerInternal.h"
#import <Foundation/Foundation.h>
#include <mach/mach_time.h>

enum { MinePendingCaptureSamples=48, MineQueuedCaptureCollections=48 };
static const size_t maximumRetainedCaptureBytes=64*1024*1024;
static const uint64_t captureAlignmentWait=250*NSEC_PER_MSEC;

static BOOL usableTimestamp(CMTime time) {
    return CMTIME_IS_NUMERIC(time) && time.timescale>0;
}

@interface AVCaptureSynchronizedData ()
- (instancetype)mineInitWithTimestamp:(CMTime)timestamp;
@end

@implementation AVCaptureSynchronizedData {
    CMTime _timestamp;
}
- (instancetype)mineInitWithTimestamp:(CMTime)timestamp {
    if ((self=[super init])) _timestamp=timestamp;
    return self;
}
- (CMTime)timestamp { return _timestamp; }
@end

@interface AVCaptureSynchronizedSampleBufferData () {
    @public size_t payloadBytes;
    @public uint64_t arrival;
}
- (instancetype)mineInitWithSample:(CMSampleBufferRef)sample timestamp:(CMTime)timestamp
                           reason:(AVCaptureOutputDataDroppedReason)reason bytes:(size_t)bytes;
@end

@implementation AVCaptureSynchronizedSampleBufferData {
    CMSampleBufferRef _sampleBuffer;
    AVCaptureOutputDataDroppedReason _droppedReason;
}
- (instancetype)mineInitWithSample:(CMSampleBufferRef)sample timestamp:(CMTime)timestamp
                           reason:(AVCaptureOutputDataDroppedReason)reason bytes:(size_t)bytes {
    if ((self=[super mineInitWithTimestamp:timestamp])) {
        _droppedReason=reason;
        if (reason==AVCaptureOutputDataDroppedReasonNone) {
            _sampleBuffer=(CMSampleBufferRef)CFRetain(sample);
            payloadBytes=bytes;
        } else {
            _sampleBuffer=MineAVCaptureCopyDroppedSample(sample,reason);
        }
        if (!_sampleBuffer) { [self release];return nil; }
        arrival=mach_absolute_time();
    }
    return self;
}
- (CMSampleBufferRef)sampleBuffer { return _sampleBuffer; }
- (BOOL)sampleBufferWasDropped { return _droppedReason!=AVCaptureOutputDataDroppedReasonNone; }
- (AVCaptureOutputDataDroppedReason)droppedReason { return _droppedReason; }
- (void)dealloc { if (_sampleBuffer) CFRelease(_sampleBuffer);[super dealloc]; }
@end

@interface AVCaptureSynchronizedDataCollection () {
    @public size_t payloadBytes;
}
- (instancetype)mineInitWithOutputs:(NSArray *)outputs samples:(NSArray *)samples bytes:(size_t)bytes;
@end

@implementation AVCaptureSynchronizedDataCollection {
    NSArray *_outputs,*_samples;
}
- (instancetype)mineInitWithOutputs:(NSArray *)outputs samples:(NSArray *)samples bytes:(size_t)bytes {
    if ((self=[super init])) {
        _outputs=[outputs copy];_samples=[samples copy];
        payloadBytes=bytes;
    }
    return self;
}
- (NSUInteger)count { return _samples.count; }
- (AVCaptureSynchronizedData *)synchronizedDataForCaptureOutput:(AVCaptureOutput *)output {
    NSUInteger index=[_outputs indexOfObjectIdenticalTo:output];
    return index==NSNotFound ? nil : _samples[index];
}
- (AVCaptureSynchronizedData *)objectForKeyedSubscript:(AVCaptureOutput *)output {
    return [self synchronizedDataForCaptureOutput:output];
}
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)state
                                  objects:(id __unsafe_unretained [])objects count:(NSUInteger)count {
    return [_samples countByEnumeratingWithState:state objects:objects count:count];
}
- (void)dealloc { [_outputs release];[_samples release];[super dealloc]; }
@end

@interface MineSynchronizedRoute : NSObject {
@public
    NSMutableArray<AVCaptureSynchronizedSampleBufferData *> *samples;
    CMTime watermark;
    BOOL active;
}
@end
@implementation MineSynchronizedRoute
- (instancetype)init {
    if ((self=[super init])) { samples=[NSMutableArray new];watermark=kCMTimeInvalid; }
    return self;
}
- (void)dealloc { [samples release];[super dealloc]; }
@end

@implementation AVCaptureDataOutputSynchronizer {
    NSArray<AVCaptureOutput *> *_dataOutputs;
    NSArray<MineSynchronizedRoute *> *_routes;
    NSMutableArray<AVCaptureSynchronizedDataCollection *> *_collections;
    __weak id<AVCaptureDataOutputSynchronizerDelegate> _delegate;
    dispatch_queue_t _delegateCallbackQueue;
    CMTime _lastCollectionPTS;
    uint64_t _generation,_scheduledGeneration,_alignmentTimerGeneration;
    size_t _retainedBytes,_inFlightBytes;
    BOOL _callbackRunning,_ownsOutputs;
}

- (instancetype)initWithDataOutputs:(NSArray<AVCaptureOutput *> *)outputs {
    if (!(self=[super init])) return nil;
    if (![outputs isKindOfClass:NSArray.class] || !outputs.count) { [self release];return nil; }
    for (NSUInteger i=0;i<outputs.count;++i) {
        AVCaptureOutput *output=outputs[i];
        if ((![output isKindOfClass:AVCaptureVideoDataOutput.class] &&
             ![output isKindOfClass:AVCaptureAudioDataOutput.class]) ||
            [outputs indexOfObjectIdenticalTo:output]!=i) {
            [self release];return nil;
        }
    }
    _dataOutputs=[outputs copy];
    NSMutableArray *routes=[NSMutableArray arrayWithCapacity:outputs.count];
    for (AVCaptureOutput *output in _dataOutputs) {
        MineSynchronizedRoute *route=[MineSynchronizedRoute new];
        route->active=[output mineSynchronizerRouteActive];
        [routes addObject:route];[route release];
    }
    _routes=[routes copy];
    _collections=[NSMutableArray new];
    _lastCollectionPTS=kCMTimeInvalid;
    _generation=1;
    for (AVCaptureOutput *output in _dataOutputs) {
        if (![output mineInstallSynchronizer:self]) { [self release];return nil; }
    }
    _ownsOutputs=YES;
    return self;
}

- (NSArray *)dataOutputs { return _dataOutputs; }
- (id<AVCaptureDataOutputSynchronizerDelegate>)delegate {
    @synchronized(self) { return [[_delegate retain] autorelease]; }
}
- (dispatch_queue_t)delegateCallbackQueue {
    @synchronized(self) { return _delegateCallbackQueue; }
}

- (void)mineReset {
    ++_generation;
    _scheduledGeneration=0;
    _alignmentTimerGeneration=0;
    [_collections removeAllObjects];
    _retainedBytes=_inFlightBytes;
    _lastCollectionPTS=kCMTimeInvalid;
    for (MineSynchronizedRoute *route in _routes) {
        route->watermark=kCMTimeInvalid;
        [route->samples removeAllObjects];
    }
}

- (void)setDelegate:(id<AVCaptureDataOutputSynchronizerDelegate>)delegate queue:(dispatch_queue_t)queue {
    if (delegate && !queue)
        @throw [NSException exceptionWithName:NSInvalidArgumentException
                                       reason:@"A callback queue is required for synchronized capture." userInfo:nil];
    BOOL wantsOutputs=delegate!=nil || queue!=NULL;
    BOOL refresh=NO;
    @synchronized(self) {
        if (_ownsOutputs==wantsOutputs && _delegate==delegate && _delegateCallbackQueue==queue) return;
        if (wantsOutputs && !_ownsOutputs) {
            for (AVCaptureOutput *output in _dataOutputs) {
                if (![output mineInstallSynchronizer:self]) {
                    for (AVCaptureOutput *acquired in _dataOutputs)
                        [acquired mineRemoveSynchronizer:self];
                    @throw [NSException exceptionWithName:NSInvalidArgumentException
                        reason:@"A data output is controlled by another synchronizer." userInfo:nil];
                }
            }
            _ownsOutputs=refresh=YES;
        } else if (!wantsOutputs) {
            for (AVCaptureOutput *output in _dataOutputs) [output mineRemoveSynchronizer:self];
            _ownsOutputs=NO;
        }
        if (queue) dispatch_retain(queue);
        if (_delegateCallbackQueue) dispatch_release(_delegateCallbackQueue);
        _delegateCallbackQueue=queue;
        _delegate=delegate;
        [self mineReset];
    }
    if (refresh) for (AVCaptureOutput *output in _dataOutputs)
        [self mineOutput:output setActive:[output mineSynchronizerRouteActive]];
}

- (void)mineScheduleCallback {
    if (_callbackRunning || _scheduledGeneration || !_collections.count || !_delegate || !_delegateCallbackQueue) return;
    uint64_t generation=_scheduledGeneration=_generation;
    __weak AVCaptureDataOutputSynchronizer *weakSelf=self;
    dispatch_async(_delegateCallbackQueue,^{ @autoreleasepool {
        AVCaptureDataOutputSynchronizer *owner=[weakSelf retain];
        [owner minePerformCallback:generation];
        [owner release];
    }});
}

- (void)minePerformCallback:(uint64_t)generation {
    AVCaptureSynchronizedDataCollection *collection=nil;
    id<AVCaptureDataOutputSynchronizerDelegate> delegate=nil;
    @synchronized(self) {
        if (generation!=_generation || generation!=_scheduledGeneration) return;
        _scheduledGeneration=0;
        if (!_collections.count || !_delegate) return;
        _callbackRunning=YES;
        collection=[_collections.firstObject retain];
        [_collections removeObjectAtIndex:0];
        _inFlightBytes=collection->payloadBytes;
        delegate=[_delegate retain];
    }
    @try {
        [delegate dataOutputSynchronizer:self didOutputSynchronizedDataCollection:collection];
    } @finally {
        [delegate release];[collection release];
        @synchronized(self) {
            _retainedBytes-=_inFlightBytes;
            _inFlightBytes=0;
            _callbackRunning=NO;
            [self mineScheduleCallback];
        }
    }
}

- (void)mineScheduleAlignment:(uint64_t)delay {
    if (_alignmentTimerGeneration) return;
    uint64_t generation=_alignmentTimerGeneration=_generation;
    __weak AVCaptureDataOutputSynchronizer *weakSelf=self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)delay),
                   dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT,0),^{ @autoreleasepool {
        AVCaptureDataOutputSynchronizer *owner=[weakSelf retain];
        if (owner) @synchronized(owner) {
            if (owner->_alignmentTimerGeneration==generation) {
                owner->_alignmentTimerGeneration=0;
                [owner mineDrain];
            }
        }
        [owner release];
    }});
}

- (void)mineDrain {
    while (YES) {
        AVCaptureSynchronizedSampleBufferData *earliest=nil;
        BOOL overCapacity=NO;
        for (MineSynchronizedRoute *route in _routes) {
            overCapacity|=route->samples.count>=MinePendingCaptureSamples;
            AVCaptureSynchronizedSampleBufferData *sample=route->samples.firstObject;
            if (sample && (!earliest || CMTimeCompare(sample.timestamp,earliest.timestamp)<0))
                earliest=sample;
        }
        if (!earliest) break;
        CMTime pts=earliest.timestamp;
        BOOL blocked=NO;
        for (MineSynchronizedRoute *route in _routes) {
            if (route->active && (!usableTimestamp(route->watermark) || CMTimeCompare(route->watermark,pts)<0)) {
                blocked=YES;
                break;
            }
        }
        if (blocked && !overCapacity) {
            // A stalled active route may never produce a watermark. Bound the
            // real-time wait and publish known captures without that route.
            CMTime age=CMClockMakeHostTimeFromSystemUnits(mach_absolute_time()-earliest->arrival);
            CMTime delay=CMTimeSubtract(CMTimeMake(captureAlignmentWait,NSEC_PER_SEC),age);
            if (delay.value>0) {
                [self mineScheduleAlignment:CMTimeConvertScale(delay,NSEC_PER_SEC,kCMTimeRoundingMethod_RoundAwayFromZero).value];
                break;
            }
        }
        NSMutableArray *outputs=[NSMutableArray array],*samples=[NSMutableArray array];
        size_t bytes=0;
        for (NSUInteger i=0;i<_routes.count;++i) {
            MineSynchronizedRoute *route=_routes[i];
            AVCaptureSynchronizedSampleBufferData *sample=route->samples.firstObject;
            if (sample && CMTimeCompare(sample.timestamp,pts)==0) {
                [outputs addObject:_dataOutputs[i]];
                [samples addObject:sample];
                bytes+=sample->payloadBytes;
                [route->samples removeObjectAtIndex:0];
            }
        }
        AVCaptureSynchronizedDataCollection *collection=[[AVCaptureSynchronizedDataCollection alloc]
            mineInitWithOutputs:outputs samples:samples bytes:bytes];
        if (_collections.count==MineQueuedCaptureCollections) {
            AVCaptureSynchronizedDataCollection *oldest=_collections.firstObject;
            _retainedBytes-=oldest->payloadBytes;
            [_collections removeObjectAtIndex:0];
        }
        [_collections addObject:collection];[collection release];
        _lastCollectionPTS=pts;
    }
    [self mineScheduleCallback];
}

- (void)mineReceiveSample:(CMSampleBufferRef)sample fromOutput:(AVCaptureOutput *)output
                   reason:(AVCaptureOutputDataDroppedReason)reason {
    if (!sample) return;
    CMTime timestamp=CMSampleBufferGetPresentationTimeStamp(sample);
    if (!usableTimestamp(timestamp)) return;
    NSUInteger index=[_dataOutputs indexOfObjectIdenticalTo:output];
    if (index==NSNotFound) return;
    BOOL discardsLate=[output isKindOfClass:AVCaptureVideoDataOutput.class] &&
        [(AVCaptureVideoDataOutput *)output alwaysDiscardsLateVideoFrames];
    CVPixelBufferRef pixel=CMSampleBufferGetImageBuffer(sample);
    size_t bytes=pixel ? CVPixelBufferGetDataSize(pixel) : CMSampleBufferGetTotalSampleSize(sample);
    @synchronized(self) {
        if (!_delegate || !_delegateCallbackQueue) return;
        MineSynchronizedRoute *route=_routes[index];
        if (!route->active ||
            (usableTimestamp(route->watermark) && CMTimeCompare(timestamp,route->watermark)<=0) ||
            (usableTimestamp(_lastCollectionPTS) && CMTimeCompare(timestamp,_lastCollectionPTS)<=0)) return;
        if (reason==AVCaptureOutputDataDroppedReasonNone) {
            if (discardsLate && (_callbackRunning || _collections.count))
                reason=AVCaptureOutputDataDroppedReasonLateData;
            else if (bytes>maximumRetainedCaptureBytes-_retainedBytes ||
                     _collections.count==MineQueuedCaptureCollections ||
                     route->samples.count>=MinePendingCaptureSamples)
                reason=AVCaptureOutputDataDroppedReasonOutOfBuffers;
        }
        AVCaptureSynchronizedSampleBufferData *value=[[AVCaptureSynchronizedSampleBufferData alloc]
            mineInitWithSample:sample timestamp:timestamp reason:reason bytes:bytes];
        route->watermark=timestamp;
        if (value) {
            _retainedBytes+=value->payloadBytes;
            [route->samples addObject:value];[value release];
        }
        [self mineDrain];
    }
}

- (void)mineOutput:(AVCaptureOutput *)output setActive:(BOOL)active {
    NSUInteger index=[_dataOutputs indexOfObjectIdenticalTo:output];
    if (index==NSNotFound) return;
    @synchronized(self) {
        _routes[index]->active=active;
        if (!active) [self mineDrain];
    }
}
- (void)mineOutputStopped:(AVCaptureOutput *)output {
    NSUInteger index=[_dataOutputs indexOfObjectIdenticalTo:output];
    if (index==NSNotFound) return;
    @synchronized(self) {
        _routes[index]->active=NO;
        [self mineReset];
    }
}
- (void)dealloc {
    for (AVCaptureOutput *output in _dataOutputs) [output mineRemoveSynchronizer:self];
    [_dataOutputs release];[_routes release];[_collections release];
    if (_delegateCallbackQueue) dispatch_release(_delegateCallbackQueue);
    [super dealloc];
}
@end
