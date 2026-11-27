/* SPDX-License-Identifier: MIT -- CoreHaptics public API surface. */
#pragma once
#import <Foundation/Foundation.h>

typedef NSString *CHHapticEventType;
typedef NSString *CHHapticEventParameterID;
typedef NSString *CHHapticDynamicParameterID;
typedef NSString *CHHapticPatternKey;

FOUNDATION_EXPORT NSErrorDomain const CHHapticErrorDomain;

FOUNDATION_EXPORT CHHapticEventType const CHHapticEventTypeHapticTransient;
FOUNDATION_EXPORT CHHapticEventType const CHHapticEventTypeHapticContinuous;
FOUNDATION_EXPORT CHHapticEventType const CHHapticEventTypeAudioContinuous;
FOUNDATION_EXPORT CHHapticEventType const CHHapticEventTypeAudioCustom;

FOUNDATION_EXPORT CHHapticEventParameterID const CHHapticEventParameterIDHapticIntensity;
FOUNDATION_EXPORT CHHapticEventParameterID const CHHapticEventParameterIDHapticSharpness;
FOUNDATION_EXPORT CHHapticEventParameterID const CHHapticEventParameterIDAttackTime;
FOUNDATION_EXPORT CHHapticEventParameterID const CHHapticEventParameterIDDecayTime;
FOUNDATION_EXPORT CHHapticEventParameterID const CHHapticEventParameterIDReleaseTime;
FOUNDATION_EXPORT CHHapticEventParameterID const CHHapticEventParameterIDSustained;
FOUNDATION_EXPORT CHHapticEventParameterID const CHHapticEventParameterIDAudioVolume;
FOUNDATION_EXPORT CHHapticEventParameterID const CHHapticEventParameterIDAudioPitch;
FOUNDATION_EXPORT CHHapticEventParameterID const CHHapticEventParameterIDAudioPan;
FOUNDATION_EXPORT CHHapticEventParameterID const CHHapticEventParameterIDAudioBrightness;

FOUNDATION_EXPORT CHHapticDynamicParameterID const CHHapticDynamicParameterIDHapticIntensityControl;
FOUNDATION_EXPORT CHHapticDynamicParameterID const CHHapticDynamicParameterIDHapticSharpnessControl;
FOUNDATION_EXPORT CHHapticDynamicParameterID const CHHapticDynamicParameterIDHapticAttackTimeControl;
FOUNDATION_EXPORT CHHapticDynamicParameterID const CHHapticDynamicParameterIDHapticDecayTimeControl;
FOUNDATION_EXPORT CHHapticDynamicParameterID const CHHapticDynamicParameterIDHapticReleaseTimeControl;
FOUNDATION_EXPORT CHHapticDynamicParameterID const CHHapticDynamicParameterIDAudioVolumeControl;
FOUNDATION_EXPORT CHHapticDynamicParameterID const CHHapticDynamicParameterIDAudioPitchControl;
FOUNDATION_EXPORT CHHapticDynamicParameterID const CHHapticDynamicParameterIDAudioPanControl;
FOUNDATION_EXPORT CHHapticDynamicParameterID const CHHapticDynamicParameterIDAudioBrightnessControl;

FOUNDATION_EXPORT CHHapticPatternKey const CHHapticPatternKeyVersion;
FOUNDATION_EXPORT CHHapticPatternKey const CHHapticPatternKeyPattern;
FOUNDATION_EXPORT CHHapticPatternKey const CHHapticPatternKeyEvent;
FOUNDATION_EXPORT CHHapticPatternKey const CHHapticPatternKeyEventType;
FOUNDATION_EXPORT CHHapticPatternKey const CHHapticPatternKeyTime;
FOUNDATION_EXPORT CHHapticPatternKey const CHHapticPatternKeyEventDuration;
FOUNDATION_EXPORT CHHapticPatternKey const CHHapticPatternKeyEventParameters;
FOUNDATION_EXPORT CHHapticPatternKey const CHHapticPatternKeyParameter;
FOUNDATION_EXPORT CHHapticPatternKey const CHHapticPatternKeyParameterID;
FOUNDATION_EXPORT CHHapticPatternKey const CHHapticPatternKeyParameterValue;
FOUNDATION_EXPORT CHHapticPatternKey const CHHapticPatternKeyParameterCurve;
FOUNDATION_EXPORT CHHapticPatternKey const CHHapticPatternKeyParameterCurveControlPoints;

FOUNDATION_EXPORT const NSTimeInterval CHHapticTimeImmediate;

typedef NS_ENUM(NSInteger, CHHapticErrorCode) {
    CHHapticErrorCodeEngineNotRunning = -4805,
    CHHapticErrorCodeOperationNotPermitted = -4806,
    CHHapticErrorCodeEngineStartTimeout = -4808,
    CHHapticErrorCodeNotSupported = -4809,
    CHHapticErrorCodeServerInitFailed = -4810,
    CHHapticErrorCodeServerInterrupted = -4811,
    CHHapticErrorCodeInvalidPatternPlayer = -4812,
    CHHapticErrorCodeInvalidPatternData = -4813,
    CHHapticErrorCodeInvalidPatternDictionary = -4814,
    CHHapticErrorCodeInvalidAudioSession = -4815,
    CHHapticErrorCodeInvalidParameterType = -4820,
    CHHapticErrorCodeInvalidEventType = -4821,
    CHHapticErrorCodeInvalidEventTime = -4822,
    CHHapticErrorCodeInvalidEventDuration = -4823,
    CHHapticErrorCodeInvalidAudioResource = -4824,
    CHHapticErrorCodeResourceNotAvailable = -4825,
    CHHapticErrorCodeBadEventEntry = -4830,
    CHHapticErrorCodeBadParameterEntry = -4831,
    CHHapticErrorCodeInvalidTime = -4840,
    CHHapticErrorCodeFileNotFound = -4851,
    CHHapticErrorCodeInsufficientPower = -4897,
    CHHapticErrorCodeUnknownError = -4898,
    CHHapticErrorCodeMemoryError = -4899,
};

typedef NS_ENUM(NSInteger, CHHapticEngineStoppedReason) {
    CHHapticEngineStoppedReasonAudioSessionInterrupt = 1,
    CHHapticEngineStoppedReasonApplicationSuspended = 2,
    CHHapticEngineStoppedReasonIdleTimeout = 3,
    CHHapticEngineStoppedReasonNotifyWhenFinished = 4,
    CHHapticEngineStoppedReasonEngineDestroyed = 5,
    CHHapticEngineStoppedReasonGameControllerDisconnect = 6,
    CHHapticEngineStoppedReasonSystemError = -1,
};

typedef NS_ENUM(NSInteger, CHHapticEngineFinishedAction) {
    CHHapticEngineFinishedActionStopEngine = 1,
    CHHapticEngineFinishedActionLeaveEngineRunning = 2,
};

typedef void (^CHHapticCompletionHandler)(NSError * _Nullable error);
typedef CHHapticEngineFinishedAction (^CHHapticEngineFinishedHandler)(NSError * _Nullable error);
typedef void (^CHHapticEngineStoppedHandler)(CHHapticEngineStoppedReason stoppedReason);
typedef void (^CHHapticEngineResetHandler)(void);

@interface CHHapticEventParameter : NSObject
@property (readonly) CHHapticEventParameterID parameterID;
@property float value;
- (instancetype)initWithParameterID:(CHHapticEventParameterID)parameterID value:(float)value;
@end

@interface CHHapticDynamicParameter : NSObject
@property (readonly) CHHapticDynamicParameterID parameterID;
@property float value;
@property NSTimeInterval relativeTime;
- (instancetype)initWithParameterID:(CHHapticDynamicParameterID)parameterID
                              value:(float)value
                       relativeTime:(NSTimeInterval)time;
@end

@interface CHHapticParameterCurveControlPoint : NSObject
@property NSTimeInterval relativeTime;
@property float value;
- (instancetype)initWithRelativeTime:(NSTimeInterval)time value:(float)value;
@end

@interface CHHapticParameterCurve : NSObject
@property (readonly) CHHapticDynamicParameterID parameterID;
@property NSTimeInterval relativeTime;
@property (readonly) NSArray<CHHapticParameterCurveControlPoint *> *controlPoints;
- (instancetype)initWithParameterID:(CHHapticDynamicParameterID)parameterID
                      controlPoints:(NSArray<CHHapticParameterCurveControlPoint *> *)controlPoints
                       relativeTime:(NSTimeInterval)relativeTime;
@end

@interface CHHapticEvent : NSObject
@property (readonly) CHHapticEventType type;
@property (readonly) NSArray<CHHapticEventParameter *> *eventParameters;
@property NSTimeInterval relativeTime;
@property NSTimeInterval duration;
- (instancetype)initWithEventType:(CHHapticEventType)type
                       parameters:(NSArray<CHHapticEventParameter *> *)eventParams
                     relativeTime:(NSTimeInterval)time;
- (instancetype)initWithEventType:(CHHapticEventType)type
                       parameters:(NSArray<CHHapticEventParameter *> *)eventParams
                     relativeTime:(NSTimeInterval)time
                         duration:(NSTimeInterval)duration;
@end

@interface CHHapticPattern : NSObject
@property (readonly, nonatomic) NSTimeInterval duration;
@property (readonly, nonatomic) NSArray<CHHapticEvent *> *events;
@property (readonly, nonatomic) NSArray<CHHapticDynamicParameter *> *parameters;
@property (readonly, nonatomic) NSArray<CHHapticParameterCurve *> *parameterCurves;
- (nullable instancetype)initWithEvents:(NSArray<CHHapticEvent *> *)events
                             parameters:(NSArray<CHHapticDynamicParameter *> *)parameters
                                  error:(NSError **)outError;
- (nullable instancetype)initWithEvents:(NSArray<CHHapticEvent *> *)events
                        parameterCurves:(NSArray<CHHapticParameterCurve *> *)parameterCurves
                                  error:(NSError **)outError;
- (nullable instancetype)initWithDictionary:(NSDictionary<CHHapticPatternKey, id> *)patternDict
                                      error:(NSError **)outError;
- (nullable instancetype)initWithContentsOfURL:(NSURL *)ahapURL error:(NSError **)outError;
- (nullable NSDictionary<CHHapticPatternKey, id> *)exportDictionaryAndReturnError:(NSError **)outError;
@end

@protocol CHHapticDeviceCapability <NSObject>
@property (readonly) BOOL supportsHaptics;
@property (readonly) BOOL supportsAudio;
@end

@protocol CHHapticPatternPlayer <NSObject>
@property BOOL isMuted;
- (BOOL)startAtTime:(NSTimeInterval)time error:(NSError **)outError;
- (BOOL)stopAtTime:(NSTimeInterval)time error:(NSError **)outError;
- (BOOL)sendParameters:(NSArray<CHHapticDynamicParameter *> *)parameters
                atTime:(NSTimeInterval)time
                 error:(NSError **)outError;
- (BOOL)scheduleParameterCurve:(CHHapticParameterCurve *)parameterCurve
                        atTime:(NSTimeInterval)time
                         error:(NSError **)outError;
- (BOOL)cancelAndReturnError:(NSError **)outError;
@end

@protocol CHHapticAdvancedPatternPlayer <CHHapticPatternPlayer>
@property BOOL loopEnabled;
@property NSTimeInterval loopEnd;
@property float playbackRate;
@property (copy, nullable) void (^completionHandler)(NSError * _Nullable error);
- (BOOL)pauseAtTime:(NSTimeInterval)time error:(NSError **)outError;
- (BOOL)resumeAtTime:(NSTimeInterval)time error:(NSError **)outError;
- (BOOL)seekToOffset:(NSTimeInterval)offsetTime error:(NSError **)outError;
@end

@interface CHHapticEngine : NSObject
@property (readonly) NSTimeInterval currentTime;
@property (copy, nullable) CHHapticEngineStoppedHandler stoppedHandler;
@property (copy, nullable) CHHapticEngineResetHandler resetHandler;
@property BOOL playsHapticsOnly;
@property BOOL playsAudioOnly;
@property BOOL isMutedForAudio;
@property BOOL isMutedForHaptics;
@property BOOL isAutoShutdownEnabled;
+ (id<CHHapticDeviceCapability>)capabilitiesForHardware;
- (nullable instancetype)initAndReturnError:(NSError **)outError;
- (void)startWithCompletionHandler:(nullable CHHapticCompletionHandler)completionHandler;
- (BOOL)startAndReturnError:(NSError **)outError;
- (void)stopWithCompletionHandler:(nullable CHHapticCompletionHandler)completionHandler;
- (void)notifyWhenPlayersFinished:(CHHapticEngineFinishedHandler)finishedHandler;
- (nullable id<CHHapticPatternPlayer>)createPlayerWithPattern:(CHHapticPattern *)pattern error:(NSError **)outError;
- (nullable id<CHHapticAdvancedPatternPlayer>)createAdvancedPlayerWithPattern:(CHHapticPattern *)pattern error:(NSError **)outError;
- (BOOL)playPatternFromURL:(NSURL *)fileURL error:(NSError **)outError;
- (BOOL)playPatternFromData:(NSData *)data error:(NSError **)outError;
@end
