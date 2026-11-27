/* SPDX-License-Identifier: MIT -- source-associated immutable segments and exact edit transactions. */
#import "MineAVCompositionInternal.h"
#include <limits.h>
#include <math.h>

static BOOL finiteTime(CMTime t){return (t.flags&kCMTimeFlags_Valid) && !(t.flags&kCMTimeFlags_ImpliedValueFlagsMask) && t.timescale>0 && !t.epoch;}
static BOOL positive(CMTime t){return finiteTime(t)&&t.value>0;}
static BOOL rangeValid(CMTimeRange r){return finiteTime(r.start)&&r.start.value>=0&&finiteTime(r.duration)&&r.duration.value>=0&&finiteTime(CMTimeRangeGetEnd(r));}
static NSError *compositionError(NSString *reason){return [NSError errorWithDomain:AVFoundationErrorDomain code:-11841 userInfo:@{NSLocalizedDescriptionKey:reason}];}
static void invalid(NSString *reason){@throw [NSException exceptionWithName:NSInvalidArgumentException reason:reason userInfo:nil];}
static CMTime exact(CMTime value){if(!finiteTime(value)||(value.flags&kCMTimeFlags_HasBeenRounded))invalid(@"The edit cannot be represented exactly with a supported CMTime timescale.");return value;}
static CMTime add(CMTime a,CMTime b){return exact(CMTimeAdd(a,b));}
static CMTime subtract(CMTime a,CMTime b){return exact(CMTimeSubtract(a,b));}
static BOOL identity(CGAffineTransform a){return a.a==1 && !a.b && !a.c && a.d==1 && !a.tx && !a.ty;}
@interface AVCompositionTrackSegment (MineInit)
- (instancetype)mineInitWithTrack:(AVAssetTrack *)track source:(CMTimeRange)source target:(CMTimeRange)target;
@end
@interface AVCompositionTrack (MineEditing)
- (instancetype)mineInitWithAsset:(AVComposition *)asset type:(NSString *)type identifier:(CMPersistentTrackID)identifier;
- (void)mineSetSegments:(NSArray *)segments;
- (AVCompositionTrack *)mineCloneInto:(AVComposition *)owner mutable:(BOOL)mutable;
- (void)mineDetach;
@end
@interface AVComposition (MineEditing)
- (void)mineSetTracks:(NSArray *)tracks;
- (void)mineEditRange:(CMTimeRange)range insert:(BOOL)insert scale:(CMTime)duration;
@end
@implementation AVCompositionTrackSegment {
    AVAsset *_sourceAsset;
    AVAssetTrack *_sourceTrack;
    NSURL *_URL;
    CMPersistentTrackID _identifier;
    CMTimeMapping _mapping;
}
+ (instancetype)compositionTrackSegmentWithURL:(NSURL *)URL trackID:(CMPersistentTrackID)identifier sourceTimeRange:(CMTimeRange)source targetTimeRange:(CMTimeRange)target {return [[[self alloc]initWithURL:URL trackID:identifier sourceTimeRange:source targetTimeRange:target]autorelease];}
+ (instancetype)compositionTrackSegmentWithTimeRange:(CMTimeRange)range{return [[[self alloc]initWithTimeRange:range]autorelease];}
- (instancetype)initWithURL:(NSURL *)URL trackID:(CMPersistentTrackID)identifier sourceTimeRange:(CMTimeRange)source targetTimeRange:(CMTimeRange)target {
    AVURLAsset *asset=[AVURLAsset URLAssetWithURL:URL options:nil];AVAssetTrack *track=[asset trackWithTrackID:identifier];
    if(!track){[self release];return nil;}return [self mineInitWithTrack:track source:source target:target];
}
- (instancetype)mineInitWithTrack:(AVAssetTrack *)track source:(CMTimeRange)source target:(CMTimeRange)target {
    if(!(self=[super init]))return nil;
    if(![track.asset isKindOfClass:AVURLAsset.class] || !rangeValid(source) || !positive(source.duration) || !rangeValid(target) || !positive(target.duration) || !CMTimeRangeContainsTimeRange(track.timeRange,source)){[self release];return nil;}
    _sourceAsset=[track.asset retain];_sourceTrack=[track retain];_URL=[[(AVURLAsset *)_sourceAsset URL]copy];_identifier=track.trackID;_mapping=CMTimeMappingMake(source,target);return self;
}
- (instancetype)initWithTimeRange:(CMTimeRange)range {
    if(!(self=[super init]))return nil;if(!rangeValid(range)||!positive(range.duration)){[self release];return nil;}_mapping=CMTimeMappingMakeEmpty(range);return self;
}
- (AVAssetTrack *)mineSourceTrack{return _sourceTrack;}
- (NSURL *)sourceURL{return _URL;}
- (CMPersistentTrackID)sourceTrackID{return _identifier;}
- (CMTimeMapping)timeMapping{return _mapping;}
- (BOOL)isEmpty{return !_sourceTrack;}
- (id)copyWithZone:(NSZone *)zone{(void)zone;return [self retain];}
- (void)dealloc{[_sourceAsset release];[_sourceTrack release];[_URL release];[super dealloc];}
@end
static CMTime endOf(NSArray *segments){return segments.count?CMTimeRangeGetEnd([(AVCompositionTrackSegment *)segments.lastObject timeMapping].target):kCMTimeZero;}
static AVCompositionTrackSegment *slice(AVCompositionTrackSegment *segment,CMTimeRange target,CMTime relocated) {
    CMTimeMapping map=segment.timeMapping;
    if(!rangeValid(target) || !positive(target.duration) || !CMTimeRangeContainsTimeRange(map.target,target))invalid(@"Invalid composition segment slice.");
    CMTimeRange destination=CMTimeRangeMake(relocated,target.duration);AVCompositionTrackSegment *result;
    if(segment.empty)result=[[[AVCompositionTrackSegment alloc]initWithTimeRange:destination]autorelease];
    else {
        CMTime start=exact(CMTimeMapTimeFromRangeToRange(target.start,map.target,map.source));
        CMTime duration=exact(CMTimeMapDurationFromRangeToRange(target.duration,map.target,map.source));
        result=[[[AVCompositionTrackSegment alloc]mineInitWithTrack:segment.mineSourceTrack source:CMTimeRangeMake(start,duration) target:destination]autorelease];
    }
    if(!result)invalid(@"The source track does not contain the requested segment slice.");return result;
}
static NSArray *extract(NSArray *segments,CMTimeRange range,CMTime at) {
    NSMutableArray *pieces=[NSMutableArray array];
    for(AVCompositionTrackSegment *segment in segments){CMTimeRange intersection=CMTimeRangeGetIntersection(segment.timeMapping.target,range);if(!positive(intersection.duration))continue;
        CMTime destination=add(at,subtract(intersection.start,range.start));[pieces addObject:slice(segment,intersection,destination)];}
    return pieces;
}
static NSArray *sourcePieces(AVAssetTrack *track,CMTimeRange range,CMTime destination) {
    if(!rangeValid(range)||!positive(range.duration)||!finiteTime(destination)||destination.value<0||!CMTimeRangeContainsTimeRange(track.timeRange,range))invalid(@"The source track must contain a finite positive source time range.");
    if([track isKindOfClass:AVCompositionTrack.class])return extract([(AVCompositionTrack *)track segments],range,destination);
    AVCompositionTrackSegment *segment=[[[AVCompositionTrackSegment alloc]mineInitWithTrack:track source:range target:CMTimeRangeMake(destination,range.duration)]autorelease];
    if(!segment)invalid(@"The source track must refer to a readable local file.");return @[segment];
}
static NSArray *inserting(NSArray *old,NSArray *pieces,CMTime position,CMTime duration) {
    if(!finiteTime(position)||position.value<0||!finiteTime(duration)||duration.value<0)invalid(@"Invalid composition insertion time.");
    if(!duration.value)return old;NSMutableArray *result=[NSMutableArray array];CMTime end=endOf(old);
    if(position.value>0)[result addObjectsFromArray:extract(old,CMTimeRangeMake(kCMTimeZero,position),kCMTimeZero)];
    if(CMTimeCompare(position,end)>0)[result addObject:[AVCompositionTrackSegment compositionTrackSegmentWithTimeRange:CMTimeRangeMake(end,subtract(position,end))]];
    [result addObjectsFromArray:pieces];
    if(CMTimeCompare(position,end)<0)[result addObjectsFromArray:extract(old,CMTimeRangeFromTimeToTime(position,end),add(position,duration))];
    return result;
}
static NSArray *removing(NSArray *old,CMTimeRange range) {
    if(!rangeValid(range))invalid(@"Invalid composition removal range.");if(!range.duration.value)return old;
    CMTime end=endOf(old),rangeEnd=CMTimeRangeGetEnd(range);NSMutableArray *result=[NSMutableArray array];
    [result addObjectsFromArray:extract(old,CMTimeRangeMake(kCMTimeZero,range.start),kCMTimeZero)];
    if(CMTimeCompare(rangeEnd,end)<0)[result addObjectsFromArray:extract(old,CMTimeRangeFromTimeToTime(rangeEnd,end),range.start)];return result;
}
static NSArray *scaling(NSArray *old,CMTimeRange range,CMTime duration) {
    if(!rangeValid(range)||!positive(range.duration)||!finiteTime(duration)||duration.value<0||CMTimeCompare(CMTimeRangeGetEnd(range),endOf(old))>0)invalid(@"Scaling requires a contained positive track range and a finite nonnegative duration.");
    if(!duration.value)return removing(old,range);NSMutableArray *result=[NSMutableArray array];
    [result addObjectsFromArray:extract(old,CMTimeRangeMake(kCMTimeZero,range.start),kCMTimeZero)];
    CMTimeRange target=CMTimeRangeMake(range.start,duration);
    for(AVCompositionTrackSegment *piece in extract(old,range,range.start)) {
        CMTimeMapping map=piece.timeMapping;CMTime start=exact(CMTimeMapTimeFromRangeToRange(map.target.start,range,target));CMTime length=exact(CMTimeMapDurationFromRangeToRange(map.target.duration,range,target));
        AVCompositionTrackSegment *changed=piece.empty?[AVCompositionTrackSegment compositionTrackSegmentWithTimeRange:CMTimeRangeMake(start,length)]:[[[AVCompositionTrackSegment alloc]mineInitWithTrack:piece.mineSourceTrack source:map.source target:CMTimeRangeMake(start,length)]autorelease];
        if(!changed)invalid(@"The scaled segment cannot be represented.");[result addObject:changed];
    }
    CMTime end=endOf(old),oldEnd=CMTimeRangeGetEnd(range);
    if(CMTimeCompare(oldEnd,end)<0)[result addObjectsFromArray:extract(old,CMTimeRangeFromTimeToTime(oldEnd,end),add(range.start,duration))];return result;
}
@implementation AVCompositionTrack {
    __weak AVComposition *_owner;
    NSString *_type;CMPersistentTrackID _identifier;
    NSArray *_segments;
    CGAffineTransform _transform;
    float _volume;BOOL _enabled;CMTimeScale _timeScale;
}
- (instancetype)mineInitWithAsset:(AVComposition *)asset type:(NSString *)type identifier:(CMPersistentTrackID)identifier {
    if((self=[super init])){_owner=asset;_type=[type copy];_identifier=identifier;_segments=[NSArray new];_transform=CGAffineTransformIdentity;_volume=1;_enabled=YES;_timeScale=600;}return self;
}
- (void)mineDetach{_owner=nil;}
- (AVAsset *)asset{return _owner;}
- (int32_t)trackID{return _identifier;}
- (NSString *)mediaType{return _type;}
- (NSArray *)segments{@synchronized(self){return [[_segments retain]autorelease];}}
- (void)mineSetSegments:(NSArray *)segments{NSArray *copy=[segments copy];@synchronized(self){[_segments release];_segments=copy;}}
- (CMTimeRange)timeRange{return CMTimeRangeMake(kCMTimeZero,endOf(self.segments));}
- (CGSize)naturalSize{CGSize result=NSZeroSize;for(AVCompositionTrackSegment *s in self.segments){CGSize v=s.mineSourceTrack.naturalSize;result.width=MAX(result.width,v.width);result.height=MAX(result.height,v.height);}return result;}
- (float)nominalFrameRate{for(AVCompositionTrackSegment *s in self.segments)if(!s.empty)return s.mineSourceTrack.nominalFrameRate;return 0;}
- (NSArray *)formatDescriptions {
    NSMutableArray *formats=[NSMutableArray array];
    for (AVCompositionTrackSegment *segment in self.segments)
        for (id format in segment.mineSourceTrack.formatDescriptions)
            if (![formats containsObject:format]) [formats addObject:format];
    return [[formats copy] autorelease];
}
- (float)estimatedDataRate{float rate=0;for(AVCompositionTrackSegment *s in self.segments)rate=MAX(rate,s.mineSourceTrack.estimatedDataRate);return rate;}
- (AVCompositionTrackSegment *)segmentForTrackTime:(CMTime)time{AVCompositionTrackSegment *last=nil;for(AVCompositionTrackSegment *s in self.segments){if(CMTimeCompare(time,CMTimeRangeGetEnd(s.timeMapping.target))<0)return s;last=s;}return last;}

- (CGAffineTransform)preferredTransform{return _transform;}
- (float)preferredVolume{return _volume;}
- (BOOL)isEnabled{return _enabled;}
- (CMTimeScale)naturalTimeScale{return _timeScale;}
- (void)mineSetTransform:(CGAffineTransform)value{_transform=value;}
- (void)mineSetVolume:(float)value{_volume=value;}
- (void)mineSetEnabled:(BOOL)value{_enabled=value;}
- (void)mineSetTimeScale:(CMTimeScale)value{_timeScale=value;}
- (AVCompositionTrack *)mineCloneInto:(AVComposition *)owner mutable:(BOOL)mutable {
    AVCompositionTrack *track=[[(mutable?AVMutableCompositionTrack.class:AVCompositionTrack.class) alloc]mineInitWithAsset:owner type:_type identifier:_identifier];
    [track mineSetSegments:self.segments];[track mineSetTransform:_transform];[track mineSetVolume:_volume];[track mineSetEnabled:_enabled];[track mineSetTimeScale:_timeScale];return track;
}
- (id)copyWithZone:(NSZone *)zone{(void)zone;return [self mineCloneInto:_owner mutable:NO];}
- (id)mutableCopyWithZone:(NSZone *)zone{(void)zone;return [self mineCloneInto:_owner mutable:YES];}
- (void)dealloc{[_segments release];[_type release];[super dealloc];}
@end
@implementation AVMutableCompositionTrack
- (BOOL)validateTrackSegments:(NSArray *)segments error:(NSError **)error {
    if(error)*error=nil;CMTime expected=kCMTimeZero;
    if(![segments isKindOfClass:NSArray.class])goto bad;
    for(AVCompositionTrackSegment *segment in segments) {
        if(![segment isKindOfClass:AVCompositionTrackSegment.class]||!rangeValid(segment.timeMapping.target)||!positive(segment.timeMapping.target.duration)||CMTimeCompare(segment.timeMapping.target.start,expected))goto bad;
        if(!segment.empty && (![segment.mineSourceTrack.mediaType isEqual:self.mediaType]||!CMTimeRangeContainsTimeRange(segment.mineSourceTrack.timeRange,segment.timeMapping.source)))goto bad;
        expected=CMTimeRangeGetEnd(segment.timeMapping.target);
    }
    return YES;
bad:if(error)*error=compositionError(@"Composition segments must be contiguous from zero with valid source tracks and positive ranges.");return NO;
}
- (void)setSegments:(NSArray *)segments{NSError *error=nil;if(![self validateTrackSegments:segments error:&error])invalid(error.localizedDescription);[self mineSetSegments:segments];}
- (BOOL)insertTimeRange:(CMTimeRange)range ofTrack:(AVAssetTrack *)track atTime:(CMTime)time error:(NSError **)error {
    if(error)*error=nil;@try {if(![track isKindOfClass:AVAssetTrack.class]||![track.mediaType isEqual:self.mediaType])invalid(@"Composition track media types must agree.");
        NSArray *pieces=sourcePieces(track,range,time);NSArray *edited=inserting(self.segments,pieces,time,range.duration);[self setSegments:edited];return YES;
    }@catch(NSException *exception){if(error)*error=compositionError(exception.reason);return NO;}
}
- (BOOL)insertTimeRanges:(NSArray *)ranges ofTracks:(NSArray *)tracks atTime:(CMTime)time error:(NSError **)error {
    if(error)*error=nil;if(![ranges isKindOfClass:NSArray.class]||![tracks isKindOfClass:NSArray.class]||ranges.count!=tracks.count){if(error)*error=compositionError(@"Every inserted source track requires a time range.");return NO;}
    AVMutableCompositionTrack *copy=[self mutableCopy];BOOL ok=YES;CMTime next=time;
    @try {for(NSUInteger i=0;i<ranges.count;++i){NSValue *value=ranges[i];if(strcmp(value.objCType,@encode(CMTimeRange)))invalid(@"Invalid insertion time range value.");CMTimeRange range=value.CMTimeRangeValue;if(![copy insertTimeRange:range ofTrack:tracks[i] atTime:next error:error]){ok=NO;break;}next=add(next,range.duration);}
        if(ok)[self mineSetSegments:copy.segments];
    }@catch(NSException *exception){ok=NO;if(error)*error=compositionError(exception.reason);}[copy release];return ok;
}
- (void)insertEmptyTimeRange:(CMTimeRange)range{if(!rangeValid(range))invalid(@"Invalid empty time range.");if(!range.duration.value)return;NSArray *pieces=@[[AVCompositionTrackSegment compositionTrackSegmentWithTimeRange:range]];[self setSegments:inserting(self.segments,pieces,range.start,range.duration)];}
- (void)removeTimeRange:(CMTimeRange)range{[self setSegments:removing(self.segments,range)];}
- (void)scaleTimeRange:(CMTimeRange)range toDuration:(CMTime)duration{[self setSegments:scaling(self.segments,range,duration)];}
- (void)setPreferredTransform:(CGAffineTransform)value{double entries[]={value.a,value.b,value.c,value.d,value.tx,value.ty};for(unsigned i=0;i<6;++i)if(!isfinite(entries[i]))invalid(@"A finite composition transform is required.");[self mineSetTransform:value];}
- (void)setPreferredVolume:(float)value{if(!isfinite(value)||value<0)invalid(@"A finite nonnegative composition volume is required.");[self mineSetVolume:value];}
- (void)setEnabled:(BOOL)value{[self mineSetEnabled:!!value];}
- (void)setNaturalTimeScale:(CMTimeScale)value{if(value<=0)invalid(@"A positive track timescale is required.");[self mineSetTimeScale:value];}
@end
@implementation AVComposition {
    NSArray *_tracks;
}
- (instancetype)init{if((self=[super init]))_tracks=[NSArray new];return self;}
- (NSArray *)tracks{@synchronized(self){return [[_tracks retain]autorelease];}}
- (void)mineSetTracks:(NSArray *)tracks{NSArray *copy=[tracks copy];@synchronized(self){[_tracks release];_tracks=copy;}}
- (NSArray *)tracksWithMediaType:(NSString *)type{NSMutableArray *tracks=[NSMutableArray array];for(AVCompositionTrack *track in self.tracks)if([track.mediaType isEqual:type])[tracks addObject:track];return [[tracks copy]autorelease];}
- (AVCompositionTrack *)trackWithTrackID:(CMPersistentTrackID)identifier{for(AVCompositionTrack *track in self.tracks)if(track.trackID==identifier)return track;return nil;}
- (CMTime)duration{CMTime duration=kCMTimeZero;for(AVCompositionTrack *track in self.tracks)if(CMTimeCompare(CMTimeRangeGetEnd(track.timeRange),duration)>0)duration=CMTimeRangeGetEnd(track.timeRange);return duration;}
- (CMTime)mineKnownDuration{return self.duration;}
- (CGSize)naturalSize{CGSize size=NSZeroSize;for(AVCompositionTrack *track in self.tracks){CGSize v=track.naturalSize;size.width=MAX(size.width,v.width);size.height=MAX(size.height,v.height);}return size;}
- (id)mineCopyMutable:(BOOL)mutable {
    AVComposition *copy=[(mutable?AVMutableComposition.class:AVComposition.class)new];NSMutableArray *tracks=[NSMutableArray array];
    for(AVCompositionTrack *track in self.tracks){AVCompositionTrack *cloned=[track mineCloneInto:copy mutable:mutable];[tracks addObject:cloned];[cloned release];}[copy mineSetTracks:tracks];return copy;
}
- (id)copyWithZone:(NSZone *)zone{(void)zone;return [self mineCopyMutable:NO];}
- (id)mutableCopyWithZone:(NSZone *)zone{(void)zone;return [self mineCopyMutable:YES];}
- (void)dealloc{for(AVCompositionTrack *track in _tracks)[track mineDetach];[_tracks release];[super dealloc];}
@end
@implementation AVMutableComposition
+ (instancetype)composition{return [[[self alloc]init]autorelease];}
- (AVMutableCompositionTrack *)addMutableTrackWithMediaType:(NSString *)type preferredTrackID:(CMPersistentTrackID)identifier {
    if(![type isEqual:AVMediaTypeAudio]&&![type isEqual:AVMediaTypeVideo])return nil;
    @synchronized(self){if(identifier && [self trackWithTrackID:identifier])return nil;
        if(!identifier){identifier=1;while([self trackWithTrackID:identifier]){if(identifier==INT_MAX)return nil;++identifier;}}
        AVMutableCompositionTrack *track=[[[AVMutableCompositionTrack alloc]mineInitWithAsset:self type:type identifier:identifier]autorelease];NSMutableArray *tracks=[self.tracks mutableCopy];[tracks addObject:track];[self mineSetTracks:tracks];[tracks release];return track;}
}
- (void)removeTrack:(AVCompositionTrack *)track{@synchronized(self){NSMutableArray *tracks=[self.tracks mutableCopy];if([tracks containsObject:track]){[track mineDetach];[tracks removeObject:track];[self mineSetTracks:tracks];}[tracks release];}}
- (void)mineEditRange:(CMTimeRange)range insert:(BOOL)insert scale:(CMTime)duration {
    if(!rangeValid(range))invalid(@"A finite nonnegative edit range is required.");
    if(CMTIME_IS_VALID(duration) && (!positive(range.duration) || !finiteTime(duration) || duration.value<0))invalid(@"Invalid scaled composition duration.");
    @synchronized(self){NSMutableArray *results=[NSMutableArray array];NSArray *tracks=self.tracks;
        for(AVMutableCompositionTrack *track in tracks){AVMutableCompositionTrack *copy=[track mutableCopy];@try{if(insert)[copy insertEmptyTimeRange:range];else if(CMTIME_IS_VALID(duration)){CMTime end=CMTimeRangeGetEnd(copy.timeRange),needed=CMTimeRangeGetEnd(range);if(CMTimeCompare(end,needed)<0)[copy insertEmptyTimeRange:CMTimeRangeFromTimeToTime(end,needed)];[copy scaleTimeRange:range toDuration:duration];}else [copy removeTimeRange:range];[results addObject:copy.segments];}@finally{[copy release];}}
        for(NSUInteger i=0;i<tracks.count;++i)[tracks[i]mineSetSegments:results[i]];
    }
}
- (void)insertEmptyTimeRange:(CMTimeRange)range{[self mineEditRange:range insert:YES scale:kCMTimeInvalid];}
- (void)removeTimeRange:(CMTimeRange)range{[self mineEditRange:range insert:NO scale:kCMTimeInvalid];}
- (void)scaleTimeRange:(CMTimeRange)range toDuration:(CMTime)duration{if(!finiteTime(duration)||duration.value<0||!rangeValid(range)||!positive(range.duration)||CMTimeCompare(CMTimeRangeGetEnd(range),self.duration)>0)invalid(@"Scaling requires a contained composition range and finite nonnegative duration.");[self mineEditRange:range insert:NO scale:duration];}
- (BOOL)insertTimeRange:(CMTimeRange)range ofAsset:(AVAsset *)asset atTime:(CMTime)time error:(NSError **)error {
    if(error)*error=nil;if(![asset isKindOfClass:AVAsset.class] || !rangeValid(range) || !positive(range.duration) || !finiteTime(time) || time.value<0 || !CMTimeRangeContainsTimeRange(CMTimeRangeMake(kCMTimeZero,asset.duration),range)){if(error)*error=compositionError(@"A readable source asset and contained positive range are required.");return NO;}
    AVMutableComposition *copy=[self mutableCopy];BOOL ok=YES;
    @try {
        [copy insertEmptyTimeRange:CMTimeRangeMake(time,range.duration)];
        NSMutableSet *used=[NSMutableSet set];
        for(AVAssetTrack *source in asset.tracks){AVMutableCompositionTrack *target=nil;for(AVMutableCompositionTrack *t in [copy tracksWithMediaType:source.mediaType])if(t.enabled && ![used containsObject:@(t.trackID)]){target=t;break;}
            if(!target)target=[copy addMutableTrackWithMediaType:source.mediaType preferredTrackID:0];if(!target)invalid(@"Unsupported source asset track type.");[used addObject:@(target.trackID)];
            CMTimeRange selected=CMTimeRangeGetIntersection(range,source.timeRange);if(!positive(selected.duration))continue;CMTime at=add(time,subtract(selected.start,range.start));
            [target removeTimeRange:CMTimeRangeMake(at,selected.duration)];
            if(![target insertTimeRange:selected ofTrack:source atTime:at error:error]){ok=NO;break;}
        }
        if(ok){NSMutableArray *tracks=[NSMutableArray array];for(AVCompositionTrack *track in copy.tracks){AVCompositionTrack *existing=[self trackWithTrackID:track.trackID];if(existing){[existing mineSetSegments:track.segments];[tracks addObject:existing];}else{AVCompositionTrack *cloned=[track mineCloneInto:self mutable:YES];[tracks addObject:cloned];[cloned release];}}[self mineSetTracks:tracks];}
    }@catch(NSException *exception){ok=NO;if(error)*error=compositionError(exception.reason);}[copy release];return ok;
}
@end
