/* SPDX-License-Identifier: MIT -- local asset playback clock, seeking, routing and item lifecycle. */
#import "MineAVPlayer.h"
#import <Foundation/NSKeyValueObserving.h>
NSNotificationName const AVPlayerItemDidPlayToEndTimeNotification=@"AVPlayerItemDidPlayToEndTimeNotification";
NSNotificationName const AVPlayerItemTimeJumpedNotification=@"AVPlayerItemTimeJumpedNotification";

@interface AVPlayerItem () {
    AVAsset *_asset; AVAudioMix *_audioMix; AVVideoComposition *_videoComposition;
    NSMutableArray *_outputs; double _host;CMTime _anchor;float _rate,_gain;
    NSError *_error;MinePlayerAudio *_audio;dispatch_source_t _endTimer;
    __weak AVPlayer *_controller;
}
@end
@implementation AVPlayerItem
+ (instancetype)playerItemWithAsset:(AVAsset *)asset{return [[[self alloc]initWithAsset:asset]autorelease];}
+ (instancetype)playerItemWithURL:(NSURL *)url{return [[[self alloc]initWithURL:url]autorelease];}
- (instancetype)initWithURL:(NSURL *)url{return [self initWithAsset:[AVAsset assetWithURL:url]];}
- (instancetype)initWithAsset:(AVAsset *)asset{
    if(![asset isKindOfClass:AVAsset.class]){[self release];return nil;}
    if((self=[super init])){
        _asset=[asset retain];_outputs=[NSMutableArray new];_anchor=kCMTimeZero;_gain=1;
        if(!minePlayerValidTime(asset.duration) || !asset.tracks.count)
            _error=[minePlayerError(@"The asset has no readable local media tracks or duration.")retain];
    }
    return self;
}
- (AVAsset *)asset{return _asset;}
- (CMTime)duration{return _asset.duration;}
- (AVPlayerItemStatus)status{@synchronized(self){return _error?AVPlayerItemStatusFailed:AVPlayerItemStatusReadyToPlay;}}
- (NSError *)error{@synchronized(self){return [[_error retain]autorelease];}}
- (AVAudioMix *)audioMix{@synchronized(self){return [[_audioMix retain]autorelease];}}
- (void)setAudioMix:(AVAudioMix *)v{
    @synchronized(self){
        AVAudioMix *copy=[v copy];[_audioMix release];_audioMix=copy;
        if(_rate){CMTime t=[self currentTime];[self mineStartAt:t rate:_rate];}
    }
}
- (AVVideoComposition *)videoComposition{@synchronized(self){return [[_videoComposition retain]autorelease];}}
- (void)setVideoComposition:(AVVideoComposition *)v{
    @synchronized(self){AVVideoComposition *copy=[v copy];[_videoComposition release];_videoComposition=copy;}
    for(AVPlayerItemOutput *out in self.outputs)[out mineMediaChanged:YES];
}
- (NSArray *)outputs{@synchronized(self){return [[_outputs copy]autorelease];}}
- (void)addOutput:(AVPlayerItemOutput *)output{
    if(![output isKindOfClass:AVPlayerItemOutput.class])
        @throw [NSException exceptionWithName:NSInvalidArgumentException reason:@"Invalid player item output." userInfo:nil];
    @synchronized(output){
        if([output mineItem])@throw [NSException exceptionWithName:NSInvalidArgumentException reason:@"This output already belongs to a player item." userInfo:nil];
        @synchronized(self){[_outputs addObject:output];}
        [output mineAttach:self];
    }
    [output mineMediaChanged:NO];
}
- (void)removeOutput:(AVPlayerItemOutput *)output{
    @synchronized(output){
        if([output mineItem]!=self)return;
        [output mineAttach:nil];@synchronized(self){[_outputs removeObjectIdenticalTo:output];}
    }
}
- (BOOL)mineAttachController:(AVPlayer *)controller{
    @synchronized(self){if(controller && _controller && controller!=_controller)return NO;_controller=controller;return YES;}
}
- (CMTime)mineTimeAtHost:(double)host{
    @synchronized(self){
        if(!isfinite(host))return kCMTimeInvalid;
        if(!_rate)return _anchor;
        CMTime t=CMTimeAdd(_anchor,CMTimeMakeWithSeconds((host-_host)*_rate,1000000000)),limit=self.duration;
        if(!minePlayerValidTime(t))return kCMTimeInvalid;
        if(CMTimeCompare(t,kCMTimeZero)<0)return kCMTimeZero;
        return CMTimeCompare(t,limit)>0?limit:t;
    }
}
- (CMTime)currentTime{return [self mineTimeAtHost:minePlayerNow()];}
- (float)mineRate{@synchronized(self){return _rate;}}
- (void)mineStopResources{
    if(_endTimer){dispatch_source_cancel(_endTimer);dispatch_release(_endTimer);_endTimer=NULL;}
    [_audio release];_audio=nil;
}
- (void)mineFinish:(dispatch_source_t)timer{
    @synchronized(self){
        if(timer!=_endTimer || !_rate)return;
        _anchor=_rate>0?self.duration:kCMTimeZero;_rate=0;[self mineStopResources];
    }
    [[NSNotificationCenter defaultCenter]postNotificationName:AVPlayerItemDidPlayToEndTimeNotification object:self];
}
- (void)mineStartAt:(CMTime)t rate:(float)rate{
    [self mineStopResources];_anchor=t;_host=minePlayerNow();_rate=0;
    if(!rate || _error)return;
    double delay=CMTimeGetSeconds(rate>0?CMTimeSubtract(self.duration,t):t)/fabs(rate);
    if(!(delay>0))return;
    if([_asset tracksWithMediaType:AVMediaTypeAudio].count){
        NSError *failure=nil;
        _audio=[[MinePlayerAudio alloc]initWithItem:self time:t rate:rate gain:_gain error:&failure];
        if(!_audio){
            [self willChangeValueForKey:@"status"];[_error release];_error=[failure retain];[self didChangeValueForKey:@"status"];
            return;
        }
    }
    _rate=rate;_host=minePlayerNow();
    dispatch_queue_t queue=dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT,0);
    _endTimer=dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER,0,0,queue);
    if(!_endTimer)return;
    __weak AVPlayerItem *weak=self;dispatch_source_t timer=_endTimer;
    dispatch_source_set_event_handler(timer,^{AVPlayerItem *item=[weak retain];[item mineFinish:timer];[item release];});
    int64_t ns=delay>(double)INT64_MAX/1e9?INT64_MAX:(int64_t)ceil(delay*1e9);
    dispatch_source_set_timer(timer,dispatch_time(DISPATCH_TIME_NOW,ns),DISPATCH_TIME_FOREVER,0);dispatch_resume(timer);
}
- (void)mineSetRate:(float)rate volume:(float)gain{
    if(!isfinite(rate))return;
    @synchronized(self){_gain=gain;if(rate==_rate)return;[self mineStartAt:[self currentTime] rate:rate];}
    for(AVPlayerItemOutput *out in self.outputs)[out mineMediaChanged:NO];
}
- (void)mineSetVolume:(float)gain{@synchronized(self){_gain=gain;[_audio setGain:gain];}}
- (void)seekToTime:(CMTime)t{[self seekToTime:t completionHandler:nil];}
- (void)seekToTime:(CMTime)t completionHandler:(void (^)(BOOL))done{[self seekToTime:t toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero completionHandler:done];}
- (void)seekToTime:(CMTime)t toleranceBefore:(CMTime)a toleranceAfter:(CMTime)b{[self seekToTime:t toleranceBefore:a toleranceAfter:b completionHandler:nil];}
- (void)seekToTime:(CMTime)t toleranceBefore:(CMTime)a toleranceAfter:(CMTime)b completionHandler:(void (^)(BOOL))done{
    BOOL ok=minePlayerValidTime(t) && (minePlayerValidTime(a)?a.value>=0:(a.flags&kCMTimeFlags_PositiveInfinity)!=0) &&
        (minePlayerValidTime(b)?b.value>=0:(b.flags&kCMTimeFlags_PositiveInfinity)!=0);
    @synchronized(self){
        ok=ok && !_error;
        if(ok){if(t.value<0)t=kCMTimeZero;if(CMTimeCompare(t,self.duration)>0)t=self.duration;[self mineStartAt:t rate:_rate];ok=!_error;}
    }
    if(ok){
        for(AVPlayerItemOutput *out in self.outputs)[out mineMediaChanged:YES];
        [[NSNotificationCenter defaultCenter]postNotificationName:AVPlayerItemTimeJumpedNotification object:self];
    }
    if(done)done(ok);
}
- (void)dealloc{
    [self mineStopResources];
    [_asset release];[_outputs release];[_videoComposition release];[_audioMix release];[_error release];[super dealloc];
}
@end

@implementation AVPlayer {AVPlayerItem *_item;float _volume,_defaultRate;BOOL _muted;}
+ (instancetype)playerWithPlayerItem:(AVPlayerItem *)item{return [[[self alloc]initWithPlayerItem:item]autorelease];}
+ (instancetype)playerWithURL:(NSURL *)url{return [[[self alloc]initWithURL:url]autorelease];}
- (instancetype)init{return [self initWithPlayerItem:nil];}
- (instancetype)initWithURL:(NSURL *)url{return [self initWithPlayerItem:[AVPlayerItem playerItemWithURL:url]];}
- (instancetype)initWithPlayerItem:(AVPlayerItem *)item{if((self=[super init])){_volume=_defaultRate=1;[self replaceCurrentItemWithPlayerItem:item];}return self;}
- (AVPlayerItem *)currentItem{@synchronized(self){return [[_item retain]autorelease];}}
- (void)replaceCurrentItemWithPlayerItem:(AVPlayerItem *)item{
    @synchronized(self){
        if(item==_item)return;
        if(item && (![item isKindOfClass:AVPlayerItem.class] || ![item mineAttachController:self]))
            @throw [NSException exceptionWithName:NSInvalidArgumentException reason:@"A player item can belong to one player at a time." userInfo:nil];
        [self willChangeValueForKey:@"currentItem"];
        float rate=[_item mineRate];[_item mineSetRate:0 volume:0];[_item mineAttachController:nil];[item retain];[_item release];_item=item;
        [_item mineSetRate:rate volume:_muted?0:_volume];
        [self didChangeValueForKey:@"currentItem"];
    }
}
- (AVPlayerStatus)status{AVPlayerItem *item=self.currentItem;return item?(AVPlayerStatus)item.status:AVPlayerStatusUnknown;}
- (NSError *)error{return self.currentItem.error;}
- (CMTime)currentTime{AVPlayerItem *item=self.currentItem;return item?[item currentTime]:kCMTimeInvalid;}
- (float)rate{return [self.currentItem mineRate];}
- (AVPlayerTimeControlStatus)timeControlStatus{return self.rate?AVPlayerTimeControlStatusPlaying:AVPlayerTimeControlStatusPaused;}
- (void)setRate:(float)r{@synchronized(self){[_item mineSetRate:r volume:_muted?0:_volume];}}
- (float)defaultRate{@synchronized(self){return _defaultRate;}}
- (void)setDefaultRate:(float)r{if(isfinite(r) && r>0)@synchronized(self){_defaultRate=r;}}
- (void)play{self.rate=self.defaultRate;}
- (void)playImmediatelyAtRate:(float)r{self.rate=r;}
- (void)pause{self.rate=0;}
- (float)volume{@synchronized(self){return _volume;}}
- (BOOL)isMuted{@synchronized(self){return _muted;}}
- (void)setVolume:(float)v{if(isfinite(v))@synchronized(self){_volume=fmaxf(0,fminf(1,v));[_item mineSetVolume:_muted?0:_volume];}}
- (void)setMuted:(BOOL)m{@synchronized(self){_muted=m;[_item mineSetVolume:_muted?0:_volume];}}
- (void)seekToTime:(CMTime)t{[self.currentItem seekToTime:t];}
- (void)seekToTime:(CMTime)t completionHandler:(void (^)(BOOL))done{AVPlayerItem *item=self.currentItem;if(item)[item seekToTime:t completionHandler:done];else if(done)done(NO);}
- (void)seekToTime:(CMTime)t toleranceBefore:(CMTime)a toleranceAfter:(CMTime)b{[self.currentItem seekToTime:t toleranceBefore:a toleranceAfter:b];}
- (void)seekToTime:(CMTime)t toleranceBefore:(CMTime)a toleranceAfter:(CMTime)b completionHandler:(void (^)(BOOL))done{
    AVPlayerItem *item=self.currentItem;if(item)[item seekToTime:t toleranceBefore:a toleranceAfter:b completionHandler:done];else if(done)done(NO);
}
- (void)dealloc{[_item mineSetRate:0 volume:0];[_item mineAttachController:nil];[_item release];[super dealloc];}
@end
