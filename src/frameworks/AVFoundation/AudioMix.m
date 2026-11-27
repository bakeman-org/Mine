/* SPDX-License-Identifier: MIT -- piecewise linear track gains, shared with the media reader. */
#import <AVFoundation/AVFoundation.h>
#include <math.h>
typedef struct { float start,end;CMTimeRange range; } MineVolumeRamp;
static BOOL mixTime(CMTime t){return CMTIME_IS_VALID(t) && !(t.flags&kCMTimeFlags_ImpliedValueFlagsMask) && t.timescale>0 && t.value>=0 && !t.epoch;}
static void mixRaise(NSString *message){@throw [NSException exceptionWithName:NSInvalidArgumentException reason:message userInfo:nil];}
@interface AVAudioMixInputParameters () {
@protected int32_t _trackID;NSString *_audioTimePitchAlgorithm;NSMutableArray *_ramps;
}
@end
@implementation AVAudioMixInputParameters
- (instancetype)init{if((self=[super init])){_ramps=[NSMutableArray new];_audioTimePitchAlgorithm=[@"Spectral"copy];}return self;}
- (int32_t)trackID{return _trackID;}
- (NSString *)audioTimePitchAlgorithm{return _audioTimePitchAlgorithm;}
- (id)copyWithZone:(NSZone *)zone {
    AVAudioMixInputParameters *copy=[[AVAudioMixInputParameters alloc]init];
    @synchronized(self){copy->_trackID=_trackID;[copy->_audioTimePitchAlgorithm release];copy->_audioTimePitchAlgorithm=[_audioTimePitchAlgorithm copy];[copy->_ramps release];copy->_ramps=[_ramps mutableCopy];}
    return copy;
}
- (BOOL)getVolumeRampForTime:(CMTime)time startVolume:(float *)start endVolume:(float *)end timeRange:(CMTimeRange *)range {
    if(!mixTime(time))return NO;
    @synchronized(self) {
        MineVolumeRamp active={1,1,CMTimeRangeMake(kCMTimeZero,kCMTimePositiveInfinity)};CMTime next=kCMTimePositiveInfinity;
        for(NSValue *value in _ramps) {
            MineVolumeRamp ramp;[value getValue:&ramp];
            if(CMTimeCompare(ramp.range.start,time)>0){next=ramp.range.start;break;}
            active=ramp;
        }
        CMTime finish=CMTimeRangeGetEnd(active.range);
        if(CMTIME_IS_VALID(finish) && !(finish.flags&kCMTimeFlags_PositiveInfinity) && CMTimeCompare(time,finish)>=0) {
            active.start=active.end;active.range=CMTimeRangeMake(finish,kCMTimePositiveInfinity);
        }
        CMTime currentEnd=CMTimeRangeGetEnd(active.range);
        if(!(next.flags&kCMTimeFlags_PositiveInfinity) && ((currentEnd.flags&kCMTimeFlags_PositiveInfinity) || CMTimeCompare(next,currentEnd)<0)) {
            double duration=CMTimeGetSeconds(active.range.duration),span=CMTimeGetSeconds(CMTimeSubtract(next,active.range.start));
            if(isfinite(duration) && duration>0)active.end=active.start+(active.end-active.start)*(float)(span/duration);
            active.range.duration=CMTimeSubtract(next,active.range.start);
        }
        if(start)*start=active.start;if(end)*end=active.end;if(range)*range=active.range;return YES;
    }
}
- (void)dealloc{[_audioTimePitchAlgorithm release];[_ramps release];[super dealloc];}
@end
@implementation AVMutableAudioMixInputParameters
+ (instancetype)audioMixInputParameters{return [[[self alloc]init]autorelease];}
+ (instancetype)audioMixInputParametersWithTrack:(AVAssetTrack *)track{AVMutableAudioMixInputParameters *p=[self audioMixInputParameters];p.trackID=track.trackID;return p;}
- (void)setTrackID:(int32_t)value{_trackID=value;}
- (void)setAudioTimePitchAlgorithm:(NSString *)value {
    if(![@[@"Spectral",@"TimeDomain",@"Varispeed"]containsObject:value])mixRaise(@"Unknown audio time-pitch algorithm.");
    NSString *copy=[value copy];[_audioTimePitchAlgorithm release];_audioTimePitchAlgorithm=copy;
}
- (void)setVolume:(float)volume atTime:(CMTime)time {[self setVolumeRampFromStartVolume:volume toEndVolume:volume timeRange:CMTimeRangeMake(time,kCMTimeZero)];}
- (void)setVolumeRampFromStartVolume:(float)start toEndVolume:(float)end timeRange:(CMTimeRange)range {
    if(!isfinite(start) || !isfinite(end) || start<0 || start>1 || end<0 || end>1 || !mixTime(range.start) || !mixTime(range.duration) || !CMTIME_IS_VALID(CMTimeRangeGetEnd(range)))mixRaise(@"Invalid volume ramp or media time range.");
    MineVolumeRamp ramp={start,end,range};
    @synchronized(self) {
        CMTime finish=CMTimeRangeGetEnd(range);NSUInteger insertion=0;
        for(NSUInteger i=0;i<_ramps.count;) {
            MineVolumeRamp old;[_ramps[i]getValue:&old];int compare=CMTimeCompare(old.range.start,range.start);
            if(compare==0 || (compare>0 && CMTimeCompare(old.range.start,finish)<0)){[_ramps removeObjectAtIndex:i];continue;}
            if(compare<0)insertion=i+1;++i;
        }
        [_ramps insertObject:[NSValue valueWithBytes:&ramp objCType:@encode(MineVolumeRamp)]atIndex:insertion];
    }
}
@end
@interface AVAudioMix () {
@protected NSArray *_inputParameters;
}
@end
@implementation AVAudioMix
- (instancetype)init{if((self=[super init]))_inputParameters=[@[]copy];return self;}
- (NSArray *)inputParameters{return _inputParameters;}
- (id)copyWithZone:(NSZone *)zone {
    AVAudioMix *copy=[AVAudioMix new];NSMutableArray *parameters=[NSMutableArray array];
    for(AVAudioMixInputParameters *p in _inputParameters){id item=[p copy];[parameters addObject:item];[item release];}
    [copy->_inputParameters release];copy->_inputParameters=[parameters copy];return copy;
}
- (void)dealloc{[_inputParameters release];[super dealloc];}
@end
@implementation AVMutableAudioMix
+ (instancetype)audioMix{return [[[self alloc]init]autorelease];}
- (void)setInputParameters:(NSArray *)values {
    if(values && ![values isKindOfClass:NSArray.class])mixRaise(@"Audio mix input parameters must be an array.");
    for(id item in values)if(![item isKindOfClass:AVAudioMixInputParameters.class])mixRaise(@"Invalid audio mix input parameters.");
    NSArray *copy=[values copy];[_inputParameters release];_inputParameters=copy?:[@[]copy];
}
@end
