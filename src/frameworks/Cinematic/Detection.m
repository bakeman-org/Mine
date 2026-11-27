/* SPDX-License-Identifier: MIT */
#import "CinematicInternal.h"
#include <math.h>
#include <string.h>

@implementation CNDecision { BOOL _userDecision; }
- (instancetype)initWithTime:(CMTime)time detectionID:(CNDetectionID)identifier strong:(BOOL)strong {
    if ((self = [super init])) {
        if (!CNFiniteTime(time) || ![CNDetection isValidDetectionID:identifier]) {
            [self release];
            return nil;
        }
        _time = time;
        _detectionID = identifier;
        _detectionGroupID = -1;
        _strongDecision = strong;
        _userDecision = YES;
    }
    return self;
}
- (instancetype)initWithTime:(CMTime)time detectionGroupID:(CNDetectionGroupID)identifier strong:(BOOL)strong {
    if ((self = [super init])) {
        if (!CNFiniteTime(time) || ![CNDetection isValidDetectionGroupID:identifier]) {
            [self release];
            return nil;
        }
        _time = time;
        _detectionID = -1;
        _detectionGroupID = identifier;
        _groupDecision = YES;
        _strongDecision = strong;
        _userDecision = YES;
    }
    return self;
}
- (BOOL)isUserDecision { return _userDecision; }
- (CNDecision *)mineDecisionAtTime:(CMTime)time user:(BOOL)user {
    CNDecision *copy=[CNDecision alloc];
    copy=_groupDecision ? [copy initWithTime:time detectionGroupID:_detectionGroupID strong:_strongDecision] :
                          [copy initWithTime:time detectionID:_detectionID strong:_strongDecision];
    if (copy)copy->_userDecision=user;
    return [copy autorelease];
}
- (id)copyWithZone:(NSZone *)zone { (void)zone; return [self retain]; }
- (NSUInteger)hash { return (NSUInteger)(_groupDecision ? _detectionGroupID : _detectionID); }
- (BOOL)isEqual:(id)object {
    if (![object isKindOfClass:CNDecision.class]) return NO;
    CNDecision *other = object;
    return _groupDecision == other.groupDecision && _strongDecision == other.strongDecision && _userDecision==other.userDecision &&
           _detectionID == other.detectionID && _detectionGroupID == other.detectionGroupID &&
           !CMTimeCompare(_time, other.time);
}
@end

static BOOL validRect(CGRect rect) {
    return isfinite(rect.origin.x) && isfinite(rect.origin.y) &&
           isfinite(rect.size.width) && isfinite(rect.size.height) &&
           rect.size.width >= 0 && rect.size.height >= 0;
}

static float readDisparity(const uint8_t *at, BOOL half) {
    if (half) {
        uint16_t bits;
        memcpy(&bits, at, sizeof(bits));
        int exponent = bits >> 10 & 31;
        int fraction = bits & 1023;
        if (exponent == 31) return NAN;
        float magnitude = ldexpf((float)(exponent ? 1024 + fraction : fraction),
                                 (exponent ? exponent : 1) - 25);
        return bits & 0x8000 ? -magnitude : magnitude;
    }
    float value;
    memcpy(&value, at, sizeof(value));
    return value;
}

@implementation CNDetection
- (instancetype)initWithTime:(CMTime)time detectionType:(CNDetectionType)type
              normalizedRect:(CGRect)rect focusDisparity:(float)disparity {
    if ((self = [super init])) {
        if (!CNFiniteTime(time) || !validRect(rect) || isinf(disparity)) {
            [self release];
            return nil;
        }
        _time = time;
        _detectionType = type;
        _normalizedRect = rect;
        _focusDisparity = disparity;
        _detectionID = -1;
        _detectionGroupID = -1;
    }
    return self;
}
- (CNDetection *)mineDetectionAtTime:(CMTime)time identifier:(CNDetectionID)identifier
                            groupID:(CNDetectionGroupID)group disparity:(float)disparity {
    CNDetection *detection = [[[CNDetection alloc] initWithTime:time detectionType:_detectionType
                                normalizedRect:_normalizedRect focusDisparity:disparity] autorelease];
    if (detection) {
        detection->_detectionID = identifier;
        detection->_detectionGroupID = group;
    }
    return detection;
}
- (id)copyWithZone:(NSZone *)zone { (void)zone; return [self retain]; }
+ (BOOL)isValidDetectionID:(CNDetectionID)identifier { return identifier >= 0; }
+ (BOOL)isValidDetectionGroupID:(CNDetectionGroupID)identifier { return identifier >= 0; }
+ (NSString *)accessibilityLabelForDetectionType:(CNDetectionType)type {
    switch (type) {
    case CNDetectionTypeHumanFace: case CNDetectionTypeHumanHead: case CNDetectionTypeHumanTorso: return @"Person";
    case CNDetectionTypeCatBody: case CNDetectionTypeCatHead: return @"Cat";
    case CNDetectionTypeDogBody: case CNDetectionTypeDogHead: return @"Dog";
    case CNDetectionTypeSportsBall: return @"Ball";
    case CNDetectionTypeAutoFocus: return @"Automatic focus";
    case CNDetectionTypeFixedFocus: return @"Fixed focus";
    default: return @"Subject";
    }
}
+ (float)disparityInNormalizedRect:(CGRect)rect sourceDisparity:(CVPixelBufferRef)pixel
                     detectionType:(CNDetectionType)type priorDisparity:(float)prior {
    if (!pixel || !validRect(rect)) return NAN;
    OSType format = CVPixelBufferGetPixelFormatType(pixel);
    BOOL half = format == kCVPixelFormatType_DisparityFloat16;
    if (!half && format != kCVPixelFormatType_DisparityFloat32) return NAN;
    size_t width = CVPixelBufferGetWidth(pixel), height = CVPixelBufferGetHeight(pixel);
    double left = fmin(1, fmax(0, rect.origin.x)), right = fmin(1, fmax(0, rect.origin.x + rect.size.width));
    double top = fmin(1, fmax(0, rect.origin.y)), bottom = fmin(1, fmax(0, rect.origin.y + rect.size.height));
    if (!width || !height || left >= right || top >= bottom ||
        CVPixelBufferLockBaseAddress(pixel, kCVPixelBufferLock_ReadOnly)) return NAN;
    size_t x0 = (size_t)floor(left * width), x1 = (size_t)ceil(right * width);
    size_t y0 = (size_t)floor(top * height), y1 = (size_t)ceil(bottom * height);
    if (x0 == x1 || y0 == y1) {
        CVPixelBufferUnlockBaseAddress(pixel, kCVPixelBufferLock_ReadOnly);
        return NAN;
    }
    size_t xStep = (x1 - x0 + 23) / 24, yStep = (y1 - y0 + 23) / 24;
    const uint8_t *base = CVPixelBufferGetBaseAddress(pixel);
    size_t stride = CVPixelBufferGetBytesPerRow(pixel), element = half ? 2 : 4;
    double weighted = 0, total = 0;
    if (base && stride / element >= width) {
        for (size_t y = y0 + yStep / 2; y < y1; y += yStep) {
            for (size_t x = x0 + xStep / 2; x < x1; x += xStep) {
                float sample = readDisparity(base + y * stride + x * element, half);
                if (!isfinite(sample) || sample <= 0) continue;
                double weight = 1;
                if (isfinite(prior) && prior > 0) weight /= 1 + fabs(sample - prior) / (prior * 0.10 + 0.001);
                if (type != CNDetectionTypeUnknown) {
                    double dx = (2.0 * x + 1 - x0 - x1) / (x1 - x0);
                    double dy = (2.0 * y + 1 - y0 - y1) / (y1 - y0);
                    weight /= 1 + dx * dx + dy * dy;
                }
                weighted += sample * weight;
                total += weight;
            }
        }
    }
    CVPixelBufferUnlockBaseAddress(pixel, kCVPixelBufferLock_ReadOnly);
    return total > 0 ? (float)(weighted / total) : NAN;
}
@end

@interface CNDetectionTrack ()
- (instancetype)mineInitWithType:(CNDetectionType)type identifier:(CNDetectionID)identifier
                      detections:(NSArray<CNDetection *> *)detections;
@end

@implementation CNDetectionTrack {
    NSArray<CNDetection *> *_detections;
    BOOL _recorded;
}
- (instancetype)mineInitWithType:(CNDetectionType)type identifier:(CNDetectionID)identifier
                      detections:(NSArray<CNDetection *> *)detections {
    if ((self = [super init])) {
        _detectionType = type;
        _detectionID = identifier;
        _detectionGroupID = -1;
        _detections = [detections copy];
    }
    return self;
}
- (void)dealloc { [_detections release]; [super dealloc]; }
- (NSArray *)mineDetections { return _detections ?: @[]; }
- (id)copyWithZone:(NSZone *)zone { (void)zone; return [self retain]; }
- (BOOL)isUserCreated { return !_recorded; }
- (void)mineSetRecordedGroup:(CNDetectionGroupID)group { _detectionGroupID=group;_recorded=YES; }
- (BOOL)isDiscrete { return _detections != nil; }
- (NSUInteger)upperBound:(CMTime)time {
    NSUInteger low = 0, high = _detections.count;
    while (low < high) {
        NSUInteger index = low + (high - low) / 2;
        if (CMTimeCompare(_detections[index].time, time) <= 0) low = index + 1;
        else high = index;
    }
    return low;
}
- (CNDetection *)detectionAtOrBeforeTime:(CMTime)time {
    if (!CNFiniteTime(time)) return nil;
    NSUInteger upper = [self upperBound:time];
    return upper ? _detections[upper - 1] : nil;
}
- (CNDetection *)detectionNearestTime:(CMTime)time {
    if (!CNFiniteTime(time)) return nil;
    NSUInteger upper = [self upperBound:time];
    CNDetection *prior = upper ? _detections[upper - 1] : nil;
    CNDetection *next = upper < _detections.count ? _detections[upper] : nil;
    if (!prior || !next) return prior ?: next;
    return CMTimeCompare(CMTimeSubtract(time, prior.time), CMTimeSubtract(next.time, time)) <= 0 ? prior : next;
}
- (NSArray<CNDetection *> *)detectionsInTimeRange:(CMTimeRange)range {
    if (!CNFiniteTime(range.start) || !CNFiniteTime(range.duration)) return @[];
    NSMutableArray *result = [NSMutableArray array];
    for (CNDetection *detection in _detections)
        if (CMTimeRangeContainsTime(range, detection.time)) [result addObject:detection];
    return [[result copy] autorelease];
}
- (CNDetectionTrack *)mineTrackWithIdentifier:(CNDetectionID)identifier {
    NSMutableArray *detections = [NSMutableArray arrayWithCapacity:_detections.count];
    for (CNDetection *detection in _detections)
        [detections addObject:[detection mineDetectionAtTime:detection.time identifier:identifier
                                                     groupID:detection.detectionGroupID disparity:detection.focusDisparity]];
    return [[[[self class] alloc] mineInitWithType:self.detectionType identifier:identifier detections:detections] autorelease];
}
@end

@implementation CNFixedDetectionTrack
- (instancetype)initWithFocusDisparity:(float)disparity {
    if (!isfinite(disparity)) { [self release]; return nil; }
    if ((self = [super mineInitWithType:CNDetectionTypeFixedFocus identifier:-1 detections:nil]))
        _focusDisparity = disparity;
    return self;
}
- (instancetype)initWithOriginalDetection:(CNDetection *)detection {
    if (![detection isKindOfClass:CNDetection.class]) { [self release]; return nil; }
    if ((self = [self initWithFocusDisparity:detection.focusDisparity])) _originalDetection = [detection retain];
    return self;
}
- (void)dealloc { [_originalDetection release]; [super dealloc]; }
- (CNDetection *)detectionAtOrBeforeTime:(CMTime)time {
    if (!CNFiniteTime(time)) return nil;
    CNDetection *fixed = [[[CNDetection alloc] initWithTime:time detectionType:CNDetectionTypeFixedFocus
                                normalizedRect:_originalDetection ? _originalDetection.normalizedRect : CGRectZero
                                focusDisparity:_focusDisparity] autorelease];
    return [fixed mineDetectionAtTime:time identifier:self.detectionID groupID:-1 disparity:_focusDisparity];
}
- (CNDetection *)detectionNearestTime:(CMTime)time { return [self detectionAtOrBeforeTime:time]; }
- (CNDetectionTrack *)mineTrackWithIdentifier:(CNDetectionID)identifier {
    CNFixedDetectionTrack *track = [[[[self class] alloc] mineInitWithType:CNDetectionTypeFixedFocus
                                                 identifier:identifier detections:nil] autorelease];
    track->_focusDisparity = _focusDisparity;
    track->_originalDetection = [_originalDetection retain];
    return track;
}
@end

@implementation CNCustomDetectionTrack
- (instancetype)initWithDetections:(NSArray<CNDetection *> *)detections smooth:(BOOL)smooth {
    if (![detections isKindOfClass:NSArray.class] || !detections.count) { [self release]; return nil; }
    for (id detection in detections) if (![detection isKindOfClass:CNDetection.class]) { [self release]; return nil; }
    NSMutableArray *ordered = [NSMutableArray arrayWithArray:detections];
    [ordered sortUsingComparator:^NSComparisonResult(CNDetection *left, CNDetection *right) {
        return CMTimeCompare(left.time, right.time);
    }];
    NSMutableArray *result = [NSMutableArray arrayWithCapacity:ordered.count];
    float previous = NAN;
    for (CNDetection *detection in ordered) {
        if ([result count] && !CMTimeCompare(((CNDetection *)result.lastObject).time, detection.time)) {
            [self release];
            return nil;
        }
        float disparity = detection.focusDisparity;
        if (smooth && isfinite(previous) && isfinite(disparity)) disparity = 0.55f * disparity + 0.45f * previous;
        if (isfinite(disparity)) previous = disparity;
        [result addObject:[detection mineDetectionAtTime:detection.time identifier:-1 groupID:-1 disparity:disparity]];
    }
    return [super mineInitWithType:((CNDetection *)ordered.firstObject).detectionType identifier:-1 detections:result];
}
@end
