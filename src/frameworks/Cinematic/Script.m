/* SPDX-License-Identifier: MIT */
#import "CinematicInternal.h"
#import "../AVFoundation/MineMovieBox.h"
#import <AVFoundation/AVFoundation.h>
#include <errno.h>
#include <math.h>
#include <string.h>

static float readFloat(const uint8_t *bytes) {
    uint32_t raw=big32(bytes);
    float result;
    memcpy(&result,&raw,sizeof(result));
    return result;
}

@interface NSObject (MineCinematicLoadProgress)
- (BOOL)isCancelled;
@end

@interface CNScriptFrame (MineRecordedFrame)
- (instancetype)mineInitWithTime:(CMTime)time disparity:(float)disparity detection:(CNDetection *)detection
                      detections:(NSArray<CNDetection *> *)detections;
@end

static CNDetection *detectionInArray(NSArray<CNDetection *> *detections,int64_t identifier,BOOL byGroup) {
    if (identifier<0)return nil;
    CNDetection *best=nil;
    for (CNDetection *detection in detections) {
        if ((byGroup ? detection.detectionGroupID : detection.detectionID)!=identifier)continue;
        if (!byGroup)return detection;
        if (!best || detection.detectionType==CNDetectionTypeHumanFace ||
            (best.detectionType==CNDetectionTypeHumanTorso && detection.detectionType==CNDetectionTypeHumanHead))
            best=detection;
    }
    return best;
}

@implementation CNScriptFrame
- (instancetype)mineInitWithTime:(CMTime)time disparity:(float)disparity detection:(CNDetection *)detection
                      detections:(NSArray<CNDetection *> *)detections {
    if ((self=[super init])) {
        _time=time;
        _focusDisparity=disparity;
        _focusDetection=[detection retain];
        _allDetections=[detections copy];
    }
    return self;
}
- (CNDetection *)detectionForID:(CNDetectionID)identifier { return detectionInArray(_allDetections,identifier,NO); }
- (CNDetection *)bestDetectionForGroupID:(CNDetectionGroupID)identifier { return detectionInArray(_allDetections,identifier,YES); }
- (id)copyWithZone:(NSZone *)zone { (void)zone;return [self retain]; }
- (void)dealloc { [_focusDetection release];[_allDetections release];[super dealloc]; }
@end

static CNDetection *parseDetection(const uint8_t *data,size_t length,CMTime time) {
    if (length<44 || big32(data)!=0)return nil;
    CNDetectionID identifier=(int64_t)big64(data+4);
    CNDetectionGroupID group=(int64_t)big64(data+12);
    CNDetectionType type=big32(data+20);
    float disparity=readFloat(data+24);
    CGRect bounds=CGRectMake(readFloat(data+28),readFloat(data+32),readFloat(data+36),readFloat(data+40));
    if (identifier<0)return nil;
    CNDetection *value=[[[CNDetection alloc] initWithTime:time detectionType:type normalizedRect:bounds
                                           focusDisparity:disparity] autorelease];
    return [value mineDetectionAtTime:time identifier:identifier groupID:group disparity:disparity];
}

static CNScriptFrame *parseFrame(NSData *data,CMTime time) {
    const uint8_t *bytes=data.bytes;
    MovieAtom frame;
    if (!movieAtomAt(bytes,0,data.length,&frame) || frame.type!='frme' || frame.end-frame.payload<4 ||
        big32(bytes+frame.payload)!=0)return nil;
    NSMutableArray *detections=[NSMutableArray array];
    CNDetectionID focusID=-1;
    CNDetectionGroupID focusGroup=-1;
    float focus=NAN;
    for (size_t cursor=frame.payload+4;cursor<frame.end;) {
        MovieAtom part;
        if (!movieAtomAt(bytes,cursor,frame.end,&part))return nil;
        cursor=part.end;
        const uint8_t *value=bytes+part.payload;
        size_t length=part.end-part.payload;
        if (length<4 || big32(value)!=0)continue;
        if (part.type=='frmh' && length>=56) {
            focusID=(int64_t)big64(value+4);
            focusGroup=(int64_t)big64(value+12);
            focus=readFloat(value+32);
        } else if (part.type=='dtcs') {
            for (size_t position=part.payload+4;position<part.end;) {
                MovieAtom atom;
                if (!movieAtomAt(bytes,position,part.end,&atom))return nil;
                position=atom.end;
                if (atom.type!='dtct')continue;
                CNDetection *detection=parseDetection(bytes+atom.payload,atom.end-atom.payload,time);
                if (!detection)return nil;
                [detections addObject:detection];
            }
        }
    }
    if (!isfinite(focus))return nil;
    CNDetection *detection=detectionInArray(detections,focusID,NO) ?: detectionInArray(detections,focusGroup,YES);
    return [[[CNScriptFrame alloc] mineInitWithTime:time disparity:focus detection:detection detections:detections] autorelease];
}

static CMTime itemTime(id entry,BOOL frame) { return frame ? [(CNScriptFrame *)entry time] : [(CNDecision *)entry time]; }

static NSUInteger lowerBound(NSArray *entries,CMTime time,BOOL frame,BOOL afterEqual) {
    NSUInteger first=0,end=entries.count;
    while (first<end) {
        NSUInteger position=first+(end-first)/2;
        int relation=CMTimeCompare(itemTime(entries[position],frame),time);
        if (relation<0 || (!relation && afterEqual))first=position+1;
        else end=position;
    }
    return first;
}

static NSArray *inside(NSArray *entries,CMTimeRange range,BOOL frame) {
    if (!CNFiniteTime(range.start) || !CNFiniteTime(range.duration) || CMTimeCompare(range.duration,kCMTimeZero)<=0)return @[];
    CMTime end=CMTimeRangeGetEnd(range);
    if (!CNFiniteTime(end))return @[];
    NSUInteger first=lowerBound(entries,range.start,frame,NO),last=lowerBound(entries,end,frame,NO);
    return [entries subarrayWithRange:NSMakeRange(first,last-first)];
}

static id nearest(NSArray *entries,CMTime time,CMTime tolerance,BOOL frame) {
    if (!CNFiniteTime(time) || !CNFiniteTime(tolerance) || CMTimeCompare(tolerance,kCMTimeZero)<0)return nil;
    NSUInteger next=lowerBound(entries,time,frame,NO);
    id before=next ? entries[next-1] : nil, after=next<entries.count ? entries[next] : nil;
    CMTime priorDistance=before ? CMTimeSubtract(time,itemTime(before,frame)) : kCMTimePositiveInfinity;
    CMTime nextDistance=after ? CMTimeSubtract(itemTime(after,frame),time) : kCMTimePositiveInfinity;
    if (CMTimeCompare(priorDistance,nextDistance)<=0)return CMTimeCompare(priorDistance,tolerance)<=0 ? before : nil;
    return CMTimeCompare(nextDistance,tolerance)<=0 ? after : nil;
}

static NSArray *readFrames(CNAssetInfo *info,NSProgress *progress) {
    AVSampleCursor *first=[info.cinematicMetadataTrack makeSampleCursorWithPresentationTimeStamp:info.timeRange.start];
    AVSampleBufferGenerator *generator=[[[AVSampleBufferGenerator alloc] initWithAsset:info.asset timebase:NULL] autorelease];
    NSMutableArray *frames=[NSMutableArray array];
    if (!first || !generator)return nil;
    while (YES) {
        @autoreleasepool {
            if ([(id)progress respondsToSelector:@selector(isCancelled)] && [(id)progress isCancelled])return nil;
            AVSampleBufferRequest *request=[[[AVSampleBufferRequest alloc] initWithStartCursor:first] autorelease];
            request.direction=AVSampleBufferRequestDirectionForward;
            request.maxSampleCount=96;
            request.preferredMinSampleCount=96;
            CMSampleBufferRef sample=[generator createSampleBufferForRequest:request];
            if (!sample)return nil;
            CMItemCount count=CMSampleBufferGetNumSamples(sample);
            AVTimedMetadataGroup *group=[[[AVTimedMetadataGroup alloc] initWithSampleBuffer:sample] autorelease];
            CFRelease(sample);
            if (!group || count<=0)return nil;
            for (AVMetadataItem *item in group.items) {
                if (![item.identifier isEqual:@"mdta/com.apple.quicktime.cinematic-video.cinematography"] ||
                    !CMTimeRangeContainsTime(info.timeRange,item.time))continue;
                CNScriptFrame *frame=parseFrame(item.dataValue,item.time);
                if (!frame)return nil;
                if (frames.count && CMTimeCompare(((CNScriptFrame *)frames.lastObject).time,frame.time)>=0)return nil;
                [frames addObject:frame];
            }
            if ([first stepInDecodeOrderByCount:count] != count)break;
        }
    }
    return frames.count ? [[frames copy] autorelease] : nil;
}

static NSArray *decisionsFromFrames(NSArray<CNScriptFrame *> *frames,NSDictionary **tracks,NSSet **groups) {
    NSMutableArray *decisions=[NSMutableArray array];
    NSMutableDictionary *detectionsByID=[NSMutableDictionary dictionary];
    NSMutableSet *allGroups=[NSMutableSet set];
    CNDetectionID previous=-1;
    for (CNScriptFrame *frame in frames) {
        if (frame.focusDetection && frame.focusDetection.detectionID!=previous) {
            previous=frame.focusDetection.detectionID;
            CNDecision *decision=[[[CNDecision alloc] initWithTime:frame.time detectionID:previous strong:NO] autorelease];
            [decisions addObject:[decision mineDecisionAtTime:frame.time user:NO]];
        }
        for (CNDetection *detection in frame.allDetections) {
            NSMutableArray *group=detectionsByID[@(detection.detectionID)];
            if (!group)detectionsByID[@(detection.detectionID)]=group=[NSMutableArray array];
            [group addObject:detection];
            if (detection.detectionGroupID>=0)[allGroups addObject:@(detection.detectionGroupID)];
        }
    }
    NSMutableDictionary *result=[NSMutableDictionary dictionary];
    for (NSNumber *identifier in detectionsByID) {
        NSArray *entries=detectionsByID[identifier];
        CNDetection *first=entries.firstObject;
        CNDetectionTrack *track=[[[CNDetectionTrack alloc] mineInitWithType:first.detectionType
                                   identifier:identifier.longLongValue detections:entries] autorelease];
        [track mineSetRecordedGroup:first.detectionGroupID];
        result[identifier]=track;
    }
    *tracks=[result copy];
    *groups=[allGroups copy];
    return [decisions copy];
}

@implementation CNScript {
    NSArray<CNScriptFrame *> *_recordedFrames;
    NSArray<CNDecision *> *_baseDecisions;
    NSDictionary<NSNumber *,CNDetectionTrack *> *_baseTracks;
    NSSet *_baseGroups;
    NSMutableArray<CNDecision *> *_decisions;
    NSMutableArray<CNDetectionTrack *> *_tracks;
    float _fNumber,_recordedFNumber;
    CNDetectionID _nextIdentifier;
}

+ (void)loadFromAsset:(AVAsset *)asset changes:(CNScriptChanges *)changes progress:(NSProgress *)progress
   completionHandler:(void (^)(CNScript *, NSError *))handler {
    if (!handler)return;
    [CNAssetInfo loadFromAsset:asset completionHandler:^(CNAssetInfo *info,NSError *error) {
        if (!info) { handler(nil,error);return; }
        NSArray *frames=readFrames(info,progress);
        if (!frames) {
            BOOL cancelled=[(id)progress respondsToSelector:@selector(isCancelled)] && [(id)progress isCancelled];
            handler(nil,[NSError errorWithDomain:NSPOSIXErrorDomain code:cancelled ? ECANCELED : ENOTSUP
                                         userInfo:@{NSLocalizedDescriptionKey:@"Cinematic focus frames could not be loaded."}]);
            return;
        }
        CNScript *script=[[[self alloc] init] autorelease];
        script->_timeRange=info.timeRange;
        script->_recordedFrames=[frames retain];
        script->_baseDecisions=decisionsFromFrames(frames,&script->_baseTracks,&script->_baseGroups);
        script->_recordedFNumber=info.mineRecordedFNumber;
        [script reloadWithChanges:changes];
        handler(script,nil);
    }];
}

- (instancetype)init {
    if ((self=[super init])) { _timeRange=kCMTimeRangeInvalid;_decisions=[NSMutableArray new];_tracks=[NSMutableArray new]; }
    return self;
}

- (void)dealloc {
    [_recordedFrames release];[_baseDecisions release];[_baseTracks release];[_baseGroups release];
    [_decisions release];[_tracks release];[super dealloc];
}

- (float)fNumber { @synchronized(self) { return _fNumber; } }
- (void)setFNumber:(float)value { if (isfinite(value) && value>0)@synchronized(self) { _fNumber=value; } }

- (NSArray *)addedDetectionTracks { @synchronized(self) { return [[_tracks copy] autorelease]; } }
- (NSArray *)baseDecisionsInTimeRange:(CMTimeRange)range { return inside(_baseDecisions,range,NO); }
- (NSArray *)userDecisionsInTimeRange:(CMTimeRange)range { @synchronized(self) { return inside(_decisions,range,NO); } }

- (NSArray *)combinedDecisions {
    NSMutableArray *result=[NSMutableArray arrayWithCapacity:_baseDecisions.count+_decisions.count];
    NSUInteger base=0,user=0;
    while (base<_baseDecisions.count && user<_decisions.count) {
        int cmp=CMTimeCompare(_baseDecisions[base].time,_decisions[user].time);
        if (cmp<0)[result addObject:_baseDecisions[base++]];
        else { [result addObject:_decisions[user++]];if (!cmp)++base; }
    }
    for (;base<_baseDecisions.count;++base)[result addObject:_baseDecisions[base]];
    for (;user<_decisions.count;++user)[result addObject:_decisions[user]];
    return result;
}

- (NSArray *)decisionsInTimeRange:(CMTimeRange)range { @synchronized(self) { return inside([self combinedDecisions],range,NO); } }
- (CNDecision *)decisionAtTime:(CMTime)time tolerance:(CMTime)tolerance {
    @synchronized(self) { return nearest([self combinedDecisions],time,tolerance,NO); }
}
- (CNDecision *)decisionBeforeTime:(CMTime)time {
    if (!CNFiniteTime(time))return nil;
    @synchronized(self) {
        NSArray *decisions=[self combinedDecisions];
        NSUInteger index=lowerBound(decisions,time,NO,NO);
        return index ? decisions[index-1] : nil;
    }
}
- (CNDecision *)decisionAfterTime:(CMTime)time {
    if (!CNFiniteTime(time))return nil;
    @synchronized(self) {
        NSArray *decisions=[self combinedDecisions];
        NSUInteger index=lowerBound(decisions,time,NO,YES);
        return index<decisions.count ? decisions[index] : nil;
    }
}
- (CNDecision *)primaryDecisionAtTime:(CMTime)time {
    if (!CNFiniteTime(time) || !CMTimeRangeContainsTime(_timeRange,time))return nil;
    @synchronized(self) {
        NSUInteger user=lowerBound(_decisions,time,NO,YES),base=lowerBound(_baseDecisions,time,NO,YES);
        CNDecision *userDecision=user ? _decisions[user-1] : nil,*recorded=base ? _baseDecisions[base-1] : nil;
        if (userDecision && (userDecision.strongDecision || !recorded || CMTimeCompare(userDecision.time,recorded.time)>=0))
            return [[userDecision retain] autorelease];
        return recorded;
    }
}

- (CNScriptFrame *)resolvedFrame:(CNScriptFrame *)frame {
    if (!frame || !_decisions.count)return frame;
    CNDecision *decision=[self primaryDecisionAtTime:frame.time];
    if (!decision.userDecision)return frame;
    CNDetection *focus;
    if (decision.groupDecision)focus=[frame bestDetectionForGroupID:decision.detectionGroupID];
    else {
        focus=[frame detectionForID:decision.detectionID];
        if (!focus)focus=[[self detectionTrackForID:decision.detectionID] detectionAtOrBeforeTime:frame.time];
    }
    if (!focus || !isfinite(focus.focusDisparity))return frame;
    NSArray *detections=[frame.allDetections containsObject:focus] ? frame.allDetections :
                                                              [frame.allDetections arrayByAddingObject:focus];
    return [[[CNScriptFrame alloc] mineInitWithTime:frame.time disparity:focus.focusDisparity
                                          detection:focus detections:detections] autorelease];
}

- (CNScriptFrame *)frameAtTime:(CMTime)time tolerance:(CMTime)tolerance {
    @synchronized(self) { return [self resolvedFrame:nearest(_recordedFrames,time,tolerance,YES)]; }
}
- (NSArray *)framesInTimeRange:(CMTimeRange)range {
    @synchronized(self) {
        NSArray *frames=inside(_recordedFrames,range,YES);
        if (!_decisions.count)return frames;
        NSMutableArray *result=[NSMutableArray arrayWithCapacity:frames.count];
        for (CNScriptFrame *frame in frames)[result addObject:[self resolvedFrame:frame]];
        return [[result copy] autorelease];
    }
}

- (CNDetectionTrack *)detectionTrackForID:(CNDetectionID)identifier {
    @synchronized(self) {
        CNDetectionTrack *recorded=_baseTracks[@(identifier)];
        if (recorded)return recorded;
        for (CNDetectionTrack *track in _tracks)if (track.detectionID==identifier)return [[track retain] autorelease];
        return nil;
    }
}
- (CNDetectionTrack *)detectionTrackForDecision:(CNDecision *)decision {
    if (!decision)return nil;
    if (!decision.groupDecision)return [self detectionTrackForID:decision.detectionID];
    CNScriptFrame *frame=nearest(_recordedFrames,decision.time,CMTimeMake(1,10),YES);
    CNDetection *detection=[frame bestDetectionForGroupID:decision.detectionGroupID];
    return detection ? [self detectionTrackForID:detection.detectionID] : nil;
}

- (BOOL)addUserDecision:(CNDecision *)decision {
    if (![decision isKindOfClass:CNDecision.class] || !CMTimeRangeContainsTime(_timeRange,decision.time))return NO;
    @synchronized(self) {
        if (decision.groupDecision ? ![_baseGroups containsObject:@(decision.detectionGroupID)] :
                                     ![self detectionTrackForID:decision.detectionID])return NO;
        NSUInteger index=lowerBound(_decisions,decision.time,NO,NO);
        CNDecision *added=[decision mineDecisionAtTime:decision.time user:YES];
        if (index<_decisions.count && !CMTimeCompare(_decisions[index].time,decision.time))_decisions[index]=added;
        else [_decisions insertObject:added atIndex:index];
        return YES;
    }
}
- (BOOL)removeUserDecision:(CNDecision *)decision {
    @synchronized(self) {
        NSUInteger index=[_decisions indexOfObject:decision];
        if (index==NSNotFound)return NO;
        [_decisions removeObjectAtIndex:index];
        return YES;
    }
}
- (void)removeAllUserDecisions { @synchronized(self) { [_decisions removeAllObjects]; } }

- (CNDetectionID)addDetectionTrack:(CNDetectionTrack *)track {
    if (![track isKindOfClass:CNFixedDetectionTrack.class] && ![track isKindOfClass:CNCustomDetectionTrack.class])return -1;
    @synchronized(self) {
        if (_nextIdentifier==INT64_MAX)return -1;
        CNDetectionID identifier=_nextIdentifier++;
        [_tracks addObject:[track mineTrackWithIdentifier:identifier]];
        return identifier;
    }
}
- (BOOL)removeDetectionTrack:(CNDetectionTrack *)track {
    if (!track.userCreated)return NO;
    @synchronized(self) {
        for (NSUInteger index=0;index<_tracks.count;++index) {
            if (_tracks[index].detectionID!=track.detectionID)continue;
            [_tracks removeObjectAtIndex:index];
            for (NSUInteger i=_decisions.count;i>0;--i)
                if (!_decisions[i-1].groupDecision && _decisions[i-1].detectionID==track.detectionID)
                    [_decisions removeObjectAtIndex:i-1];
            return YES;
        }
        return NO;
    }
}

- (CNScriptChanges *)changes {
    @synchronized(self) {
        return [[[CNScriptChanges alloc] mineInitWithFNumber:_fNumber decisions:_decisions tracks:_tracks] autorelease];
    }
}

- (CNScriptChanges *)changesTrimmedByTimeRange:(CMTimeRange)range {
    if (!CNFiniteTime(range.start) || !CNFiniteTime(range.duration) || CMTimeCompare(range.duration,kCMTimeZero)<=0)return nil;
    @synchronized(self) {
        NSMutableArray *tracks=[NSMutableArray array],*decisions=[NSMutableArray array];
        NSMutableSet *kept=[NSMutableSet set];
        for (CNDetectionTrack *track in _tracks) {
            if ([track isKindOfClass:CNFixedDetectionTrack.class]) {
                CNFixedDetectionTrack *fixed=(CNFixedDetectionTrack *)track;
                CNDetection *original=fixed.originalDetection;
                CNFixedDetectionTrack *copy;
                if (original) {
                    original=[original mineDetectionAtTime:CMTimeSubtract(original.time,range.start)
                                                 identifier:original.detectionID groupID:original.detectionGroupID
                                                  disparity:original.focusDisparity];
                    copy=[[[CNFixedDetectionTrack alloc] initWithOriginalDetection:original] autorelease];
                } else copy=[[[CNFixedDetectionTrack alloc] initWithFocusDisparity:fixed.focusDisparity] autorelease];
                [tracks addObject:[copy mineTrackWithIdentifier:fixed.detectionID]];
            } else {
                NSMutableArray *trimmed=[NSMutableArray array];
                for (CNDetection *detection in [track detectionsInTimeRange:range])
                    [trimmed addObject:[detection mineDetectionAtTime:CMTimeSubtract(detection.time,range.start)
                                                          identifier:track.detectionID groupID:detection.detectionGroupID
                                                           disparity:detection.focusDisparity]];
                if (!trimmed.count)continue;
                CNCustomDetectionTrack *copy=[[[CNCustomDetectionTrack alloc] initWithDetections:trimmed smooth:NO] autorelease];
                [tracks addObject:[copy mineTrackWithIdentifier:track.detectionID]];
            }
            [kept addObject:@(track.detectionID)];
        }
        NSArray *window=inside(_decisions,range,NO);
        CNDecision *earlier=[self primaryDecisionAtTime:range.start];
        if (earlier.userDecision && CMTimeCompare(earlier.time,range.start)<0)window=[@[earlier] arrayByAddingObjectsFromArray:window];
        for (CNDecision *decision in window) {
            if (!decision.groupDecision && !_baseTracks[@(decision.detectionID)] && ![kept containsObject:@(decision.detectionID)])continue;
            CMTime time=CMTimeMaximum(kCMTimeZero,CMTimeSubtract(decision.time,range.start));
            [decisions addObject:[decision mineDecisionAtTime:time user:YES]];
        }
        return [[[CNScriptChanges alloc] mineInitWithFNumber:_fNumber decisions:decisions tracks:tracks] autorelease];
    }
}

- (void)reloadWithChanges:(CNScriptChanges *)changes {
    @synchronized(self) {
        _fNumber=_recordedFNumber;
        _nextIdentifier=1;
        [_tracks removeAllObjects];[_decisions removeAllObjects];
        for (NSNumber *identifier in _baseTracks)
            if (identifier.longLongValue>=_nextIdentifier)_nextIdentifier=identifier.longLongValue==INT64_MAX ? INT64_MAX : identifier.longLongValue+1;
        if (![changes isKindOfClass:CNScriptChanges.class])return;
        self.fNumber=changes.fNumber;
        for (CNDetectionTrack *track in changes.addedDetectionTracks) {
            if (track.detectionID<0 || [self detectionTrackForID:track.detectionID])continue;
            [_tracks addObject:track];
            if (track.detectionID>=_nextIdentifier)_nextIdentifier=track.detectionID==INT64_MAX ? INT64_MAX : track.detectionID+1;
        }
        for (CNDecision *decision in changes.userDecisions)[self addUserDecision:decision];
    }
}
@end
