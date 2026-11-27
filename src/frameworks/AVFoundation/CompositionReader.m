/* SPDX-License-Identifier: MIT -- real file samples traversing immutable composition mappings. */
#import "MineAVCompositionInternal.h"
#include <string.h>

@interface MineCompositionPiece : NSObject {
@public AVCompositionTrackSegment *segment;CMTimeRange target,source;
}
@end
@implementation MineCompositionPiece
- (void)dealloc{[segment release];[super dealloc];}
@end
static NSError *readError(NSString *reason){return [NSError errorWithDomain:AVFoundationErrorDomain code:-11838 userInfo:@{NSLocalizedDescriptionKey:reason}];}
static BOOL finite(CMTime t){return (t.flags&kCMTimeFlags_Valid)&&!(t.flags&kCMTimeFlags_ImpliedValueFlagsMask)&&t.timescale>0&&!t.epoch;}
static BOOL positive(CMTime t){return finite(t)&&t.value>0;}
static BOOL transformIdentity(CGAffineTransform t){return t.a==1 && !t.b && !t.c && t.d==1 && !t.tx && !t.ty;}
@implementation MineAVCompositionReader {
    NSArray *_segments,*_ranges,*_pieces;
    NSString *_mediaType;
    NSDictionary *_settings;
    NSUInteger _pieceIndex;
    AVAssetReader *_reader;
    AVAssetReaderTrackOutput *_output;
    NSError *_error;
    BOOL _audio;
}
- (instancetype)initWithTracks:(NSArray *)tracks settings:(NSDictionary *)settings audioMix:(AVAudioMix *)mix error:(NSError **)error {
    if(error)*error=nil;if(!(self=[super init]))return nil;
    if(tracks.count!=1 || ![tracks.firstObject isKindOfClass:AVCompositionTrack.class] || mix)goto unsupported;
    AVCompositionTrack *track=tracks.firstObject;
    if(!track.enabled || !transformIdentity(track.preferredTransform) || track.preferredVolume!=1)goto unsupported;
    _audio=[track.mediaType isEqual:AVMediaTypeAudio];
    if(!_audio && ![track.mediaType isEqual:AVMediaTypeVideo])goto unsupported;
    _segments=[track.segments copy];_mediaType=[track.mediaType copy];
    _settings=[(settings?:(_audio?@{AVFormatIDKey:@(kAudioFormatLinearPCM),AVLinearPCMBitDepthKey:@16}:nil))copy];
    return self;
unsupported:if(error)*error=readError(@"The composition reader needs one enabled untransformed video or PCM audio track without an audio mix.");[self release];return nil;
}
- (NSError *)error{return _error;}
- (BOOL)setTimeRanges:(NSArray *)ranges error:(NSError **)error {
    if(error)*error=nil;NSMutableArray *pieces=[NSMutableArray array];
    for(NSValue *value in ranges) {
        if(![value isKindOfClass:NSValue.class] || strcmp(value.objCType,@encode(CMTimeRange)))goto unsupported;
        CMTimeRange range=value.CMTimeRangeValue;
        if(!finite(range.start) || range.start.value<0 || !(range.duration.flags&kCMTimeFlags_Valid) || range.duration.epoch ||
            (!(range.duration.flags&kCMTimeFlags_PositiveInfinity)&&(!finite(range.duration)||range.duration.value<0)))goto unsupported;
        CMTime end=(range.duration.flags&kCMTimeFlags_PositiveInfinity)?(_segments.count?CMTimeRangeGetEnd([(AVCompositionTrackSegment *)_segments.lastObject timeMapping].target):kCMTimeZero):CMTimeRangeGetEnd(range);
        for(AVCompositionTrackSegment *segment in _segments) {
            CMTimeRange target=CMTimeRangeGetIntersection(segment.timeMapping.target,CMTimeRangeFromTimeToTime(range.start,end));
            if(!positive(target.duration))continue;
            if(segment.empty)goto unsupported;
            if(_audio && CMTimeCompare(segment.timeMapping.source.duration,segment.timeMapping.target.duration))goto unsupported;
            MineCompositionPiece *piece=[MineCompositionPiece new];piece->segment=[segment retain];piece->target=target;
            piece->source=CMTimeRangeMake(CMTimeMapTimeFromRangeToRange(target.start,segment.timeMapping.target,segment.timeMapping.source),CMTimeMapDurationFromRangeToRange(target.duration,segment.timeMapping.target,segment.timeMapping.source));
            if(!finite(piece->source.start)||!positive(piece->source.duration)){[piece release];goto unsupported;}
            [pieces addObject:piece];[piece release];
        }
    }
    [_ranges release];_ranges=[ranges copy];[_pieces release];_pieces=[pieces copy];_pieceIndex=0;
    [_reader cancelReading];[_reader release];_reader=nil;[_output release];_output=nil;[_error release];_error=nil;return YES;
unsupported:if(error)*error=readError(@"The selected composition ranges include an empty segment, unsupported audio time scaling, or an unrepresentable mapping.");return NO;
}
- (BOOL)mineOpenPiece {
    if(_pieceIndex>=_pieces.count)return NO;
    MineCompositionPiece *piece=_pieces[_pieceIndex];AVAssetTrack *source=piece->segment.mineSourceTrack;NSError *error=nil;
    _reader=[[AVAssetReader alloc]initWithAsset:source.asset error:&error];
    _output=[[AVAssetReaderTrackOutput alloc]initWithTrack:source outputSettings:_settings];
    if(!_reader || !_output || ![_reader canAddOutput:_output])goto fail;
    _reader.timeRange=piece->source;[_reader addOutput:_output];
    if(![_reader startReading]){error=_reader.error;goto fail;}return YES;
fail:[_error release];_error=[(error?:readError(@"A composition source track cannot produce the requested samples."))retain];[_reader release];_reader=nil;[_output release];_output=nil;return NO;
}
- (CMSampleBufferRef)copyNextSampleBuffer {
    if(_error)return NULL;
    while(_pieceIndex<_pieces.count) {
        if(!_reader && ![self mineOpenPiece])return NULL;
        CMSampleBufferRef sample=[_output copyNextSampleBuffer];
        if(!sample) {
            if(_reader.status==AVAssetReaderStatusFailed){[_error release];_error=[_reader.error retain];return NULL;}
            [_reader release];_reader=nil;[_output release];_output=nil;++_pieceIndex;continue;
        }
        MineCompositionPiece *piece=_pieces[_pieceIndex];CMSampleTimingInfo original={0};CMTime sourcePTS=CMSampleBufferGetPresentationTimeStamp(sample),sourceDuration=CMSampleBufferGetDuration(sample);
        if(!finite(sourcePTS) || !CMTimeRangeContainsTime(piece->source,sourcePTS)){CFRelease(sample);continue;}
        CMTime sourceEnd=CMTimeAdd(sourcePTS,sourceDuration),limit=CMTimeRangeGetEnd(piece->source);
        if(finite(sourceEnd) && CMTimeCompare(sourceEnd,limit)>0)sourceDuration=CMTimeSubtract(limit,sourcePTS);
        CMTime targetPTS=CMTimeMapTimeFromRangeToRange(sourcePTS,piece->source,piece->target),targetDuration=CMTimeMapDurationFromRangeToRange(sourceDuration,piece->source,piece->target);
        if(!finite(targetPTS)||!positive(targetDuration)) {CFRelease(sample);[_error release];_error=[readError(@"The source sample timing cannot be represented on the composition timeline.")retain];return NULL;}
        CMSampleBufferRef result=NULL;OSStatus status;
        if(_audio) {
            CMItemCount count=CMSampleBufferGetNumSamples(sample);size_t bytes=CMSampleBufferGetTotalSampleSize(sample);
            status=CMSampleBufferGetSampleTimingInfo(sample,0,&original);
            original.presentationTimeStamp=targetPTS;original.decodeTimeStamp=kCMTimeInvalid;
            size_t size=count>0?bytes/(size_t)count:0;
            if(!status)status=CMSampleBufferCreate(NULL,CMSampleBufferGetDataBuffer(sample),YES,NULL,NULL,CMSampleBufferGetFormatDescription(sample),count,1,&original,1,&size,&result);
        } else {
            CMSampleTimingInfo timing={targetDuration,targetPTS,kCMTimeInvalid};
            status=CMSampleBufferCreateReadyWithImageBuffer(NULL,CMSampleBufferGetImageBuffer(sample),CMSampleBufferGetFormatDescription(sample),&timing,&result);
        }
        CFRelease(sample);
        if(status){[_error release];_error=[readError(@"The composition sample could not retain its source data.")retain];return NULL;}
        return result;
    }
    return NULL;
}
- (void)dealloc{[_reader cancelReading];[_reader release];[_output release];[_segments release];[_ranges release];[_pieces release];[_mediaType release];[_settings release];[_error release];[super dealloc];}
@end
