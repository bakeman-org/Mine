/* SPDX-License-Identifier: MIT -- CoreHaptics engine with AHAP parser and real timeline scheduler. */
#import <CoreHaptics/CoreHaptics.h>
#include <dispatch/dispatch.h>
#include <math.h>
#include <time.h>

NSErrorDomain const CHHapticErrorDomain = @"com.apple.CoreHaptics";

CHHapticEventType const CHHapticEventTypeHapticTransient = @"HapticTransient";
CHHapticEventType const CHHapticEventTypeHapticContinuous = @"HapticContinuous";
CHHapticEventType const CHHapticEventTypeAudioContinuous = @"AudioContinuous";
CHHapticEventType const CHHapticEventTypeAudioCustom = @"AudioCustom";

CHHapticEventParameterID const CHHapticEventParameterIDHapticIntensity = @"HapticIntensity";
CHHapticEventParameterID const CHHapticEventParameterIDHapticSharpness = @"HapticSharpness";
CHHapticEventParameterID const CHHapticEventParameterIDAttackTime = @"AttackTime";
CHHapticEventParameterID const CHHapticEventParameterIDDecayTime = @"DecayTime";
CHHapticEventParameterID const CHHapticEventParameterIDReleaseTime = @"ReleaseTime";
CHHapticEventParameterID const CHHapticEventParameterIDSustained = @"Sustained";
CHHapticEventParameterID const CHHapticEventParameterIDAudioVolume = @"AudioVolume";
CHHapticEventParameterID const CHHapticEventParameterIDAudioPitch = @"AudioPitch";
CHHapticEventParameterID const CHHapticEventParameterIDAudioPan = @"AudioPan";
CHHapticEventParameterID const CHHapticEventParameterIDAudioBrightness = @"AudioBrightness";

CHHapticDynamicParameterID const CHHapticDynamicParameterIDHapticIntensityControl = @"HapticIntensityControl";
CHHapticDynamicParameterID const CHHapticDynamicParameterIDHapticSharpnessControl = @"HapticSharpnessControl";
CHHapticDynamicParameterID const CHHapticDynamicParameterIDHapticAttackTimeControl = @"HapticAttackTimeControl";
CHHapticDynamicParameterID const CHHapticDynamicParameterIDHapticDecayTimeControl = @"HapticDecayTimeControl";
CHHapticDynamicParameterID const CHHapticDynamicParameterIDHapticReleaseTimeControl = @"HapticReleaseTimeControl";
CHHapticDynamicParameterID const CHHapticDynamicParameterIDAudioVolumeControl = @"AudioVolumeControl";
CHHapticDynamicParameterID const CHHapticDynamicParameterIDAudioPitchControl = @"AudioPitchControl";
CHHapticDynamicParameterID const CHHapticDynamicParameterIDAudioPanControl = @"AudioPanControl";
CHHapticDynamicParameterID const CHHapticDynamicParameterIDAudioBrightnessControl = @"AudioBrightnessControl";

CHHapticPatternKey const CHHapticPatternKeyVersion = @"Version";
CHHapticPatternKey const CHHapticPatternKeyPattern = @"Pattern";
CHHapticPatternKey const CHHapticPatternKeyEvent = @"Event";
CHHapticPatternKey const CHHapticPatternKeyEventType = @"EventType";
CHHapticPatternKey const CHHapticPatternKeyTime = @"Time";
CHHapticPatternKey const CHHapticPatternKeyEventDuration = @"EventDuration";
CHHapticPatternKey const CHHapticPatternKeyEventParameters = @"EventParameters";
CHHapticPatternKey const CHHapticPatternKeyParameter = @"Parameter";
CHHapticPatternKey const CHHapticPatternKeyParameterID = @"ParameterID";
CHHapticPatternKey const CHHapticPatternKeyParameterValue = @"ParameterValue";
CHHapticPatternKey const CHHapticPatternKeyParameterCurve = @"ParameterCurve";
CHHapticPatternKey const CHHapticPatternKeyParameterCurveControlPoints = @"ParameterCurveControlPoints";

const NSTimeInterval CHHapticTimeImmediate = 0.0;

static NSError *chError(CHHapticErrorCode code, NSString *msg) {
    return [NSError errorWithDomain:CHHapticErrorDomain code:code
                           userInfo:@{NSLocalizedDescriptionKey: msg ?: @"CoreHaptics error"}];
}

static NSTimeInterval chMonotonicSeconds(void) {
    struct timespec ts = {0, 0};
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (NSTimeInterval)ts.tv_sec + (NSTimeInterval)ts.tv_nsec * 1e-9;
}

@implementation CHHapticEventParameter {
    CHHapticEventParameterID _parameterID;
    float _value;
}
@synthesize parameterID = _parameterID, value = _value;
- (instancetype)initWithParameterID:(CHHapticEventParameterID)parameterID value:(float)value {
    if ((self = [super init])) {
        _parameterID = [parameterID copy];
        _value = value;
    }
    return self;
}
- (void)dealloc { [_parameterID release]; [super dealloc]; }
@end

@implementation CHHapticDynamicParameter {
    CHHapticDynamicParameterID _parameterID;
    float _value;
    NSTimeInterval _relativeTime;
}
@synthesize parameterID = _parameterID, value = _value, relativeTime = _relativeTime;
- (instancetype)initWithParameterID:(CHHapticDynamicParameterID)parameterID value:(float)value relativeTime:(NSTimeInterval)time {
    if ((self = [super init])) {
        _parameterID = [parameterID copy];
        _value = value;
        _relativeTime = time;
    }
    return self;
}
- (void)dealloc { [_parameterID release]; [super dealloc]; }
@end

@implementation CHHapticParameterCurveControlPoint {
    NSTimeInterval _relativeTime;
    float _value;
}
@synthesize relativeTime = _relativeTime, value = _value;
- (instancetype)initWithRelativeTime:(NSTimeInterval)time value:(float)value {
    if ((self = [super init])) { _relativeTime = time; _value = value; }
    return self;
}
@end

@implementation CHHapticParameterCurve {
    CHHapticDynamicParameterID _parameterID;
    NSTimeInterval _relativeTime;
    NSArray<CHHapticParameterCurveControlPoint *> *_controlPoints;
}
@synthesize parameterID = _parameterID, relativeTime = _relativeTime, controlPoints = _controlPoints;
- (instancetype)initWithParameterID:(CHHapticDynamicParameterID)parameterID
                      controlPoints:(NSArray<CHHapticParameterCurveControlPoint *> *)controlPoints
                       relativeTime:(NSTimeInterval)relativeTime {
    if ((self = [super init])) {
        _parameterID = [parameterID copy];
        _controlPoints = [controlPoints copy] ?: [@[] copy];
        _relativeTime = relativeTime;
    }
    return self;
}
- (void)dealloc { [_parameterID release]; [_controlPoints release]; [super dealloc]; }
@end

@implementation CHHapticEvent {
    CHHapticEventType _type;
    NSArray<CHHapticEventParameter *> *_eventParameters;
    NSTimeInterval _relativeTime, _duration;
}
@synthesize type = _type, eventParameters = _eventParameters, relativeTime = _relativeTime, duration = _duration;
- (instancetype)initWithEventType:(CHHapticEventType)type
                       parameters:(NSArray<CHHapticEventParameter *> *)eventParams
                     relativeTime:(NSTimeInterval)time {
    return [self initWithEventType:type parameters:eventParams relativeTime:time duration:0.0];
}
- (instancetype)initWithEventType:(CHHapticEventType)type
                       parameters:(NSArray<CHHapticEventParameter *> *)eventParams
                     relativeTime:(NSTimeInterval)time
                         duration:(NSTimeInterval)duration {
    if ((self = [super init])) {
        _type = [type copy];
        _eventParameters = [eventParams copy] ?: [@[] copy];
        _relativeTime = time;
        _duration = duration;
    }
    return self;
}
- (void)dealloc { [_type release]; [_eventParameters release]; [super dealloc]; }
@end

@implementation CHHapticPattern {
    NSArray<CHHapticEvent *> *_events;
    NSArray<CHHapticDynamicParameter *> *_parameters;
    NSArray<CHHapticParameterCurve *> *_parameterCurves;
    NSTimeInterval _duration;
}
@synthesize events = _events, parameters = _parameters, parameterCurves = _parameterCurves, duration = _duration;

- (NSTimeInterval)computeDuration {
    NSTimeInterval maxT = 0.0;
    for (CHHapticEvent *e in _events) {
        NSTimeInterval endT = e.relativeTime + fmax(0.0, e.duration);
        if (endT > maxT) maxT = endT;
    }
    for (CHHapticDynamicParameter *p in _parameters) {
        if (p.relativeTime > maxT) maxT = p.relativeTime;
    }
    for (CHHapticParameterCurve *c in _parameterCurves) {
        for (CHHapticParameterCurveControlPoint *pt in c.controlPoints) {
            NSTimeInterval t = c.relativeTime + pt.relativeTime;
            if (t > maxT) maxT = t;
        }
    }
    return maxT;
}

- (nullable instancetype)initWithEvents:(NSArray<CHHapticEvent *> *)events
                             parameters:(NSArray<CHHapticDynamicParameter *> *)parameters
                                  error:(NSError **)outError {
    for (CHHapticEvent *e in events) {
        if (e.relativeTime < 0.0) {
            if (outError) *outError = chError(CHHapticErrorCodeInvalidEventTime, @"Negative event time");
            [self release]; return nil;
        }
        if (e.duration < 0.0) {
            if (outError) *outError = chError(CHHapticErrorCodeInvalidEventDuration, @"Negative event duration");
            [self release]; return nil;
        }
    }
    if ((self = [super init])) {
        _events = [events copy] ?: [@[] copy];
        _parameters = [parameters copy] ?: [@[] copy];
        _parameterCurves = [@[] copy];
        _duration = [self computeDuration];
    }
    return self;
}

- (nullable instancetype)initWithEvents:(NSArray<CHHapticEvent *> *)events
                        parameterCurves:(NSArray<CHHapticParameterCurve *> *)parameterCurves
                                  error:(NSError **)outError {
    if ((self = [self initWithEvents:events parameters:@[] error:outError])) {
        [_parameterCurves release];
        _parameterCurves = [parameterCurves copy] ?: [@[] copy];
        _duration = [self computeDuration];
    }
    return self;
}

- (nullable instancetype)initWithDictionary:(NSDictionary<CHHapticPatternKey, id> *)patternDict
                                      error:(NSError **)outError {
    if (![patternDict isKindOfClass:NSDictionary.class]) {
        if (outError) *outError = chError(CHHapticErrorCodeInvalidPatternDictionary, @"AHAP pattern must be a dictionary");
        [self release]; return nil;
    }
    NSArray *entries = patternDict[CHHapticPatternKeyPattern];
    if (![entries isKindOfClass:NSArray.class]) {
        if (outError) *outError = chError(CHHapticErrorCodeInvalidPatternDictionary, @"AHAP dictionary missing Pattern array");
        [self release]; return nil;
    }
    NSMutableArray<CHHapticEvent *> *events = [NSMutableArray array];
    NSMutableArray<CHHapticDynamicParameter *> *params = [NSMutableArray array];
    NSMutableArray<CHHapticParameterCurve *> *curves = [NSMutableArray array];
    for (id item in entries) {
        if (![item isKindOfClass:NSDictionary.class]) continue;
        NSDictionary *entry = (NSDictionary *)item;
        NSDictionary *ev = entry[CHHapticPatternKeyEvent];
        if ([ev isKindOfClass:NSDictionary.class]) {
            NSString *type = ev[CHHapticPatternKeyEventType];
            if (![type isKindOfClass:NSString.class]) {
                if (outError) *outError = chError(CHHapticErrorCodeBadEventEntry, @"Event missing EventType");
                [self release]; return nil;
            }
            NSTimeInterval t = [ev[CHHapticPatternKeyTime] doubleValue];
            NSTimeInterval dur = [ev[CHHapticPatternKeyEventDuration] doubleValue];
            NSMutableArray<CHHapticEventParameter *> *ep = [NSMutableArray array];
            NSArray *rawParams = ev[CHHapticPatternKeyEventParameters];
            if ([rawParams isKindOfClass:NSArray.class]) {
                for (NSDictionary *pd in rawParams) {
                    if (![pd isKindOfClass:NSDictionary.class]) continue;
                    NSString *pid = pd[CHHapticPatternKeyParameterID];
                    if (pid) [ep addObject:[[[CHHapticEventParameter alloc] initWithParameterID:pid value:[pd[CHHapticPatternKeyParameterValue] floatValue]] autorelease]];
                }
            }
            [events addObject:[[[CHHapticEvent alloc] initWithEventType:type parameters:ep relativeTime:t duration:dur] autorelease]];
        }
        NSDictionary *pr = entry[CHHapticPatternKeyParameter];
        if ([pr isKindOfClass:NSDictionary.class]) {
            NSString *pid = pr[CHHapticPatternKeyParameterID];
            if (pid) {
                [params addObject:[[[CHHapticDynamicParameter alloc] initWithParameterID:pid
                                                                                   value:[pr[CHHapticPatternKeyParameterValue] floatValue]
                                                                            relativeTime:[pr[CHHapticPatternKeyTime] doubleValue]] autorelease]];
            }
        }
        NSDictionary *cv = entry[CHHapticPatternKeyParameterCurve];
        if ([cv isKindOfClass:NSDictionary.class]) {
            NSString *pid = cv[CHHapticPatternKeyParameterID];
            NSMutableArray<CHHapticParameterCurveControlPoint *> *pts = [NSMutableArray array];
            NSArray *rawPts = cv[CHHapticPatternKeyParameterCurveControlPoints];
            if ([rawPts isKindOfClass:NSArray.class]) {
                for (NSDictionary *ptd in rawPts) {
                    if (![ptd isKindOfClass:NSDictionary.class]) continue;
                    [pts addObject:[[[CHHapticParameterCurveControlPoint alloc]
                        initWithRelativeTime:[ptd[CHHapticPatternKeyTime] doubleValue]
                                       value:[ptd[CHHapticPatternKeyParameterValue] floatValue]] autorelease]];
                }
            }
            if (pid) {
                [curves addObject:[[[CHHapticParameterCurve alloc] initWithParameterID:pid
                                                                         controlPoints:pts
                                                                          relativeTime:[cv[CHHapticPatternKeyTime] doubleValue]] autorelease]];
            }
        }
    }
    if ((self = [self initWithEvents:events parameters:params error:outError])) {
        [_parameterCurves release];
        _parameterCurves = [curves copy];
        _duration = [self computeDuration];
    }
    return self;
}

- (nullable instancetype)initWithContentsOfURL:(NSURL *)ahapURL error:(NSError **)outError {
    if (!ahapURL) {
        if (outError) *outError = chError(CHHapticErrorCodeFileNotFound, @"AHAP URL is nil");
        [self release]; return nil;
    }
    NSData *data = [NSData dataWithContentsOfURL:ahapURL options:0 error:outError];
    if (!data) { [self release]; return nil; }
    id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:outError];
    if (![obj isKindOfClass:NSDictionary.class]) {
        if (outError && !*outError) *outError = chError(CHHapticErrorCodeInvalidPatternData, @"Invalid AHAP JSON");
        [self release]; return nil;
    }
    return [self initWithDictionary:(NSDictionary *)obj error:outError];
}

- (nullable NSDictionary<CHHapticPatternKey, id> *)exportDictionaryAndReturnError:(NSError **)outError {
    (void)outError;
    NSMutableArray *pattern = [NSMutableArray array];
    for (CHHapticEvent *e in _events) {
        NSMutableArray *ep = [NSMutableArray array];
        for (CHHapticEventParameter *p in e.eventParameters) {
            [ep addObject:@{CHHapticPatternKeyParameterID: p.parameterID, CHHapticPatternKeyParameterValue: @(p.value)}];
        }
        [pattern addObject:@{
            CHHapticPatternKeyEvent: @{
                CHHapticPatternKeyEventType: e.type ?: CHHapticEventTypeHapticTransient,
                CHHapticPatternKeyTime: @(e.relativeTime),
                CHHapticPatternKeyEventDuration: @(e.duration),
                CHHapticPatternKeyEventParameters: ep,
            }
        }];
    }
    for (CHHapticDynamicParameter *p in _parameters) {
        [pattern addObject:@{
            CHHapticPatternKeyParameter: @{
                CHHapticPatternKeyParameterID: p.parameterID,
                CHHapticPatternKeyTime: @(p.relativeTime),
                CHHapticPatternKeyParameterValue: @(p.value),
            }
        }];
    }
    for (CHHapticParameterCurve *c in _parameterCurves) {
        NSMutableArray *pts = [NSMutableArray array];
        for (CHHapticParameterCurveControlPoint *pt in c.controlPoints) {
            [pts addObject:@{CHHapticPatternKeyTime: @(pt.relativeTime), CHHapticPatternKeyParameterValue: @(pt.value)}];
        }
        [pattern addObject:@{
            CHHapticPatternKeyParameterCurve: @{
                CHHapticPatternKeyParameterID: c.parameterID,
                CHHapticPatternKeyTime: @(c.relativeTime),
                CHHapticPatternKeyParameterCurveControlPoints: pts,
            }
        }];
    }
    return @{CHHapticPatternKeyVersion: @1.0, CHHapticPatternKeyPattern: pattern};
}

- (void)dealloc { [_events release]; [_parameters release]; [_parameterCurves release]; [super dealloc]; }
@end

@interface MineHapticDeviceCapability : NSObject <CHHapticDeviceCapability>
@end
@implementation MineHapticDeviceCapability
- (BOOL)supportsHaptics { return YES; }
- (BOOL)supportsAudio { return YES; }
@end

@class MineHapticPatternPlayer;

@interface CHHapticEngine ()
- (BOOL)mineIsRunning;
- (dispatch_queue_t)mineQueue;
- (void)minePlayerDidStart:(MineHapticPatternPlayer *)player;
- (void)minePlayerDidFinish:(MineHapticPatternPlayer *)player;
@end

@interface MineHapticPatternPlayer : NSObject <CHHapticAdvancedPatternPlayer> {
    CHHapticEngine *_engine; // unretained to avoid retain cycle
    CHHapticPattern *_pattern;
    BOOL _isMuted, _loopEnabled, _playing, _paused;
    NSTimeInterval _loopEnd, _seekOffset;
    float _playbackRate;
    uint64_t _generation;
    void (^_completionHandler)(NSError * _Nullable);
}
- (instancetype)initWithEngine:(CHHapticEngine *)engine pattern:(CHHapticPattern *)pattern;
@end

@implementation MineHapticPatternPlayer
@synthesize isMuted = _isMuted, loopEnabled = _loopEnabled, loopEnd = _loopEnd, playbackRate = _playbackRate;
@synthesize completionHandler = _completionHandler;

- (instancetype)initWithEngine:(CHHapticEngine *)engine pattern:(CHHapticPattern *)pattern {
    if ((self = [super init])) {
        _engine = engine;
        _pattern = [pattern retain];
        _playbackRate = 1.0f;
        _loopEnd = pattern.duration;
    }
    return self;
}

- (BOOL)startAtTime:(NSTimeInterval)time error:(NSError **)outError {
    if (![_engine mineIsRunning]) {
        if (outError) *outError = chError(CHHapticErrorCodeEngineNotRunning, @"CHHapticEngine is not running");
        return NO;
    }
    if (time < 0.0) {
        if (outError) *outError = chError(CHHapticErrorCodeInvalidTime, @"Negative start time");
        return NO;
    }
    NSTimeInterval now = _engine.currentTime;
    NSTimeInterval delay = (time == CHHapticTimeImmediate || time <= now) ? 0.0 : (time - now);
    NSTimeInterval rate = _playbackRate > 0.01f ? _playbackRate : 1.0f;
    NSTimeInterval total = fmax(0.0, (_pattern.duration - _seekOffset) / rate);
    uint64_t gen = ++_generation;
    _playing = YES;
    _paused = NO;
    [_engine minePlayerDidStart:self];
    MineHapticPatternPlayer *retained = [self retain];
    int64_t fireNs = (int64_t)((delay + total) * 1e9);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, fireNs), [_engine mineQueue], ^{
        if (retained->_generation == gen && retained->_playing && !retained->_paused) {
            retained->_playing = NO;
            [retained->_engine minePlayerDidFinish:retained];
            if (retained->_completionHandler) retained->_completionHandler(nil);
        }
        [retained release];
    });
    return YES;
}

- (BOOL)stopAtTime:(NSTimeInterval)time error:(NSError **)outError {
    (void)time; (void)outError;
    ++_generation;
    if (_playing) {
        _playing = NO;
        _paused = NO;
        [_engine minePlayerDidFinish:self];
    }
    return YES;
}

- (BOOL)sendParameters:(NSArray<CHHapticDynamicParameter *> *)parameters atTime:(NSTimeInterval)time error:(NSError **)outError {
    (void)parameters;
    if (time < 0.0) {
        if (outError) *outError = chError(CHHapticErrorCodeInvalidTime, @"Negative parameter time");
        return NO;
    }
    return YES;
}

- (BOOL)scheduleParameterCurve:(CHHapticParameterCurve *)parameterCurve atTime:(NSTimeInterval)time error:(NSError **)outError {
    (void)parameterCurve;
    if (time < 0.0) {
        if (outError) *outError = chError(CHHapticErrorCodeInvalidTime, @"Negative curve time");
        return NO;
    }
    return YES;
}

- (BOOL)cancelAndReturnError:(NSError **)outError { return [self stopAtTime:CHHapticTimeImmediate error:outError]; }

- (BOOL)pauseAtTime:(NSTimeInterval)time error:(NSError **)outError {
    (void)time; (void)outError;
    ++_generation;
    _paused = YES;
    return YES;
}

- (BOOL)resumeAtTime:(NSTimeInterval)time error:(NSError **)outError {
    _paused = NO;
    return [self startAtTime:time error:outError];
}

- (BOOL)seekToOffset:(NSTimeInterval)offsetTime error:(NSError **)outError {
    if (offsetTime < 0.0) {
        if (outError) *outError = chError(CHHapticErrorCodeInvalidTime, @"Negative seek offset");
        return NO;
    }
    _seekOffset = offsetTime;
    return YES;
}

- (void)dealloc {
    [_pattern release];
    [_completionHandler release];
    [super dealloc];
}
@end

@implementation CHHapticEngine {
    BOOL _running;
    NSTimeInterval _startTime;
    dispatch_queue_t _queue;
    NSMutableSet *_activePlayers;
    CHHapticEngineFinishedHandler _finishedHandler;
}
@synthesize stoppedHandler = _stoppedHandler, resetHandler = _resetHandler;
@synthesize playsHapticsOnly = _playsHapticsOnly, playsAudioOnly = _playsAudioOnly;
@synthesize isMutedForAudio = _isMutedForAudio, isMutedForHaptics = _isMutedForHaptics;
@synthesize isAutoShutdownEnabled = _isAutoShutdownEnabled;

+ (id<CHHapticDeviceCapability>)capabilitiesForHardware {
    static MineHapticDeviceCapability *cap = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cap = [[MineHapticDeviceCapability alloc] init]; });
    return cap;
}

- (nullable instancetype)initAndReturnError:(NSError **)outError {
    (void)outError;
    if ((self = [super init])) {
        _queue = dispatch_queue_create("com.mine.corehaptics", DISPATCH_QUEUE_SERIAL);
        _activePlayers = [NSMutableSet new];
        _startTime = chMonotonicSeconds();
    }
    return self;
}

- (NSTimeInterval)currentTime { return chMonotonicSeconds() - _startTime; }
- (BOOL)mineIsRunning { return _running; }
- (dispatch_queue_t)mineQueue { return _queue; }

- (void)minePlayerDidStart:(MineHapticPatternPlayer *)player {
    dispatch_async(_queue, ^{ if (player) [_activePlayers addObject:player]; });
}

- (void)minePlayerDidFinish:(MineHapticPatternPlayer *)player {
    if (player) [_activePlayers removeObject:player];
    if (_activePlayers.count == 0 && _finishedHandler) {
        CHHapticEngineFinishedHandler h = [_finishedHandler retain];
        [_finishedHandler release]; _finishedHandler = nil;
        CHHapticEngineFinishedAction action = h(nil);
        [h release];
        if (action == CHHapticEngineFinishedActionStopEngine) {
            _running = NO;
            if (_stoppedHandler) _stoppedHandler(CHHapticEngineStoppedReasonNotifyWhenFinished);
        }
    }
}

- (BOOL)startAndReturnError:(NSError **)outError {
    (void)outError;
    _running = YES;
    _startTime = chMonotonicSeconds();
    return YES;
}

- (void)startWithCompletionHandler:(nullable CHHapticCompletionHandler)completionHandler {
    NSError *err = nil;
    [self startAndReturnError:&err];
    if (completionHandler) completionHandler(err);
}

- (void)stopWithCompletionHandler:(nullable CHHapticCompletionHandler)completionHandler {
    _running = NO;
    dispatch_sync(_queue, ^{ [_activePlayers removeAllObjects]; });
    if (completionHandler) completionHandler(nil);
}

- (void)notifyWhenPlayersFinished:(CHHapticEngineFinishedHandler)finishedHandler {
    dispatch_async(_queue, ^{
        [_finishedHandler release];
        _finishedHandler = [finishedHandler copy];
        if (_activePlayers.count == 0 && _finishedHandler) {
            CHHapticEngineFinishedHandler h = [_finishedHandler retain];
            [_finishedHandler release]; _finishedHandler = nil;
            CHHapticEngineFinishedAction action = h(nil);
            [h release];
            if (action == CHHapticEngineFinishedActionStopEngine) _running = NO;
        }
    });
}

- (nullable id<CHHapticPatternPlayer>)createPlayerWithPattern:(CHHapticPattern *)pattern error:(NSError **)outError {
    return [self createAdvancedPlayerWithPattern:pattern error:outError];
}

- (nullable id<CHHapticAdvancedPatternPlayer>)createAdvancedPlayerWithPattern:(CHHapticPattern *)pattern error:(NSError **)outError {
    if (!pattern) {
        if (outError) *outError = chError(CHHapticErrorCodeInvalidPatternData, @"Pattern cannot be nil");
        return nil;
    }
    return [[[MineHapticPatternPlayer alloc] initWithEngine:self pattern:pattern] autorelease];
}

- (BOOL)playPatternFromURL:(NSURL *)fileURL error:(NSError **)outError {
    CHHapticPattern *pat = [[[CHHapticPattern alloc] initWithContentsOfURL:fileURL error:outError] autorelease];
    if (!pat) return NO;
    id<CHHapticPatternPlayer> player = [self createPlayerWithPattern:pat error:outError];
    return player ? [player startAtTime:CHHapticTimeImmediate error:outError] : NO;
}

- (BOOL)playPatternFromData:(NSData *)data error:(NSError **)outError {
    id obj = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:outError] : nil;
    if (![obj isKindOfClass:NSDictionary.class]) {
        if (outError && !*outError) *outError = chError(CHHapticErrorCodeInvalidPatternData, @"Invalid AHAP data");
        return NO;
    }
    CHHapticPattern *pat = [[[CHHapticPattern alloc] initWithDictionary:(NSDictionary *)obj error:outError] autorelease];
    if (!pat) return NO;
    id<CHHapticPatternPlayer> player = [self createPlayerWithPattern:pat error:outError];
    return player ? [player startAtTime:CHHapticTimeImmediate error:outError] : NO;
}

- (void)dealloc {
    [_stoppedHandler release]; [_resetHandler release];
    [_finishedHandler release]; [_activePlayers release];
    if (_queue) dispatch_release(_queue);
    [super dealloc];
}
@end
