/* SPDX-License-Identifier: MIT */
#import "CinematicInternal.h"
#include <math.h>

static NSArray *encodeTime(CMTime time) { return @[@(time.value),@(time.timescale),@(time.epoch)]; }
static NSArray *encodeRect(CGRect rect) {
    return @[@(rect.origin.x),@(rect.origin.y),@(rect.size.width),@(rect.size.height)];
}

static BOOL isNumber(id value) { return [value isKindOfClass:NSNumber.class]; }
static BOOL numericArray(NSArray *values,NSUInteger count) {
    if (![values isKindOfClass:NSArray.class] || values.count!=count)return NO;
    for (id value in values)if (!isNumber(value))return NO;
    return YES;
}

static CMTime decodeTime(NSArray *array) {
    if (!numericArray(array,3) || [array[1] longLongValue]<=0 || [array[1] longLongValue]>INT32_MAX)
        return kCMTimeInvalid;
    return CMTimeMakeWithEpoch([array[0] longLongValue],[array[1] intValue],[array[2] longLongValue]);
}

static NSDictionary *encodeDetection(CNDetection *detection) {
    NSMutableDictionary *value=[NSMutableDictionary dictionaryWithDictionary:@{
        @"time":encodeTime(detection.time),@"type":@(detection.detectionType),@"rect":encodeRect(detection.normalizedRect)}];
    if (isfinite(detection.focusDisparity))value[@"disparity"]=@(detection.focusDisparity);
    return value;
}

static CNDetection *decodeDetection(NSDictionary *value) {
    if (![value isKindOfClass:NSDictionary.class] || !isNumber(value[@"type"]))return nil;
    CMTime time=decodeTime(value[@"time"]);
    NSArray *rect=value[@"rect"];
    if (!CNFiniteTime(time) || !numericArray(rect,4) || (value[@"disparity"] && !isNumber(value[@"disparity"])))return nil;
    CGRect bounds=CGRectMake([rect[0] doubleValue],[rect[1] doubleValue],[rect[2] doubleValue],[rect[3] doubleValue]);
    return [[[CNDetection alloc] initWithTime:time detectionType:[value[@"type"] integerValue]
                normalizedRect:bounds focusDisparity:value[@"disparity"] ? [value[@"disparity"] floatValue] : NAN] autorelease];
}

static NSDictionary *encodeTrack(CNDetectionTrack *track) {
    if ([track isKindOfClass:CNFixedDetectionTrack.class]) {
        CNFixedDetectionTrack *fixed=(CNFixedDetectionTrack *)track;
        NSMutableDictionary *value=[NSMutableDictionary dictionaryWithDictionary:@{
            @"id":@(fixed.detectionID),@"fixed":@(fixed.focusDisparity)}];
        if (fixed.originalDetection)value[@"original"]=encodeDetection(fixed.originalDetection);
        return value;
    }
    NSMutableArray *detections=[NSMutableArray array];
    for (CNDetection *detection in [track mineDetections])[detections addObject:encodeDetection(detection)];
    return @{@"id":@(track.detectionID),@"detections":detections};
}

static CNDetectionTrack *decodeTrack(NSDictionary *value) {
    if (![value isKindOfClass:NSDictionary.class] || !isNumber(value[@"id"]))return nil;
    CNDetectionID identifier=[value[@"id"] longLongValue];
    if (identifier<0)return nil;
    CNDetectionTrack *track=nil;
    if (value[@"fixed"]) {
        if (!isNumber(value[@"fixed"]))return nil;
        if (value[@"original"]) {
            CNDetection *original=decodeDetection(value[@"original"]);
            if (!original || original.focusDisparity!=[value[@"fixed"] floatValue])return nil;
            track=[[[CNFixedDetectionTrack alloc] initWithOriginalDetection:original] autorelease];
        } else track=[[[CNFixedDetectionTrack alloc] initWithFocusDisparity:[value[@"fixed"] floatValue]] autorelease];
    } else {
        NSArray *stored=value[@"detections"];
        if (![stored isKindOfClass:NSArray.class])return nil;
        NSMutableArray *detections=[NSMutableArray arrayWithCapacity:stored.count];
        for (NSDictionary *record in stored) {
            CNDetection *detection=decodeDetection(record);
            if (!detection)return nil;
            [detections addObject:detection];
        }
        track=[[[CNCustomDetectionTrack alloc] initWithDetections:detections smooth:NO] autorelease];
    }
    return [track mineTrackWithIdentifier:identifier];
}

static NSDictionary *encodeDecision(CNDecision *decision) {
    return @{@"time":encodeTime(decision.time),@"group":@(decision.groupDecision),@"strong":@(decision.strongDecision),
             @"id":@(decision.groupDecision ? decision.detectionGroupID : decision.detectionID)};
}

static CNDecision *decodeDecision(NSDictionary *value) {
    if (![value isKindOfClass:NSDictionary.class] || !isNumber(value[@"id"]) ||
        !isNumber(value[@"group"]) || !isNumber(value[@"strong"]))return nil;
    CMTime time=decodeTime(value[@"time"]);
    int64_t identifier=[value[@"id"] longLongValue];
    BOOL strong=[value[@"strong"] boolValue];
    CNDecision *decision=[CNDecision alloc];
    return [([value[@"group"] boolValue] ? [decision initWithTime:time detectionGroupID:identifier strong:strong]
                                        : [decision initWithTime:time detectionID:identifier strong:strong]) autorelease];
}

@implementation CNScriptChanges
- (instancetype)mineInitWithFNumber:(float)aperture decisions:(NSArray<CNDecision *> *)decisions
                              tracks:(NSArray<CNDetectionTrack *> *)tracks {
    if ((self=[super init])) {
        if (!isfinite(aperture) || aperture<=0) { [self release];return nil; }
        _fNumber=aperture;
        _userDecisions=[decisions copy];
        _addedDetectionTracks=[tracks copy];
    }
    return self;
}

- (instancetype)initWithDataRepresentation:(NSData *)data {
    id plist=[data isKindOfClass:NSData.class] ? [NSPropertyListSerialization propertyListWithData:data
                                  options:NSPropertyListImmutable format:NULL error:NULL] : nil;
    if (![plist isKindOfClass:NSDictionary.class] || ![plist[@"version"] isEqual:@1] || !isNumber(plist[@"fNumber"]) ||
        ![plist[@"tracks"] isKindOfClass:NSArray.class] || ![plist[@"decisions"] isKindOfClass:NSArray.class]) {
        [self release];return nil;
    }
    NSMutableArray *tracks=[NSMutableArray array],*decisions=[NSMutableArray array];
    NSMutableSet *identifiers=[NSMutableSet set];
    for (NSDictionary *record in plist[@"tracks"]) {
        CNDetectionTrack *track=decodeTrack(record);
        if (!track || [identifiers containsObject:@(track.detectionID)]) { [self release];return nil; }
        [identifiers addObject:@(track.detectionID)];[tracks addObject:track];
    }
    for (NSDictionary *record in plist[@"decisions"]) {
        CNDecision *decision=decodeDecision(record);
        if (!decision) { [self release];return nil; }
        [decisions addObject:decision];
    }
    return [self mineInitWithFNumber:[plist[@"fNumber"] floatValue] decisions:decisions tracks:tracks];
}

- (NSData *)dataRepresentation {
    NSMutableArray *tracks=[NSMutableArray array],*decisions=[NSMutableArray array];
    for (CNDetectionTrack *track in _addedDetectionTracks)[tracks addObject:encodeTrack(track)];
    for (CNDecision *decision in _userDecisions)[decisions addObject:encodeDecision(decision)];
    return [NSPropertyListSerialization dataWithPropertyList:@{@"version":@1,@"fNumber":@(_fNumber),
             @"tracks":tracks,@"decisions":decisions} format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
}

- (void)dealloc { [_userDecisions release];[_addedDetectionTracks release];[super dealloc]; }
@end
