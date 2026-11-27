/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>

typedef NS_ENUM(NSInteger, SFSpeechRecognizerAuthorizationStatus) {
    SFSpeechRecognizerAuthorizationStatusNotDetermined,
    SFSpeechRecognizerAuthorizationStatusDenied,
    SFSpeechRecognizerAuthorizationStatusRestricted,
    SFSpeechRecognizerAuthorizationStatusAuthorized,
};

typedef NS_ENUM(NSInteger, SFSpeechRecognitionTaskState) {
    SFSpeechRecognitionTaskStateStarting,
    SFSpeechRecognitionTaskStateRunning,
    SFSpeechRecognitionTaskStateFinishing,
    SFSpeechRecognitionTaskStateCanceling,
    SFSpeechRecognitionTaskStateCompleted,
};

typedef NS_ENUM(NSInteger, SFSpeechRecognitionTaskHint) {
    SFSpeechRecognitionTaskHintUnspecified,
    SFSpeechRecognitionTaskHintDictation,
    SFSpeechRecognitionTaskHintSearch,
    SFSpeechRecognitionTaskHintConfirmation,
};

@class SFSpeechRecognizer, SFSpeechRecognitionTask, SFSpeechRecognitionResult;

@interface SFTranscriptionSegment : NSObject
@property(nonatomic, readonly, copy) NSString *substring;
@property(nonatomic, readonly) NSRange substringRange;
@property(nonatomic, readonly) NSTimeInterval timestamp, duration;
@property(nonatomic, readonly) float confidence;
@property(nonatomic, readonly, copy) NSArray<NSString *> *alternativeSubstrings;
@end

@interface SFTranscription : NSObject
@property(nonatomic, readonly, copy) NSString *formattedString;
@property(nonatomic, readonly, copy) NSArray<SFTranscriptionSegment *> *segments;
@end

@interface SFSpeechRecognitionResult : NSObject
@property(nonatomic, readonly, getter=isFinal) BOOL final;
@property(nonatomic, readonly) SFTranscription *bestTranscription;
@property(nonatomic, readonly, copy) NSArray<SFTranscription *> *transcriptions;
@end

@interface SFSpeechRecognitionRequest : NSObject
@property(nonatomic) BOOL shouldReportPartialResults;
@property(nonatomic) BOOL requiresOnDeviceRecognition;
@property(nonatomic) SFSpeechRecognitionTaskHint taskHint;
@end

@interface SFSpeechURLRecognitionRequest : SFSpeechRecognitionRequest
- (instancetype)initWithURL:(NSURL *)URL;
@property(nonatomic, readonly, copy) NSURL *URL;
@end

@interface SFSpeechRecognitionTask : NSObject
@property(nonatomic, readonly) SFSpeechRecognitionTaskState state;
@property(nonatomic, readonly, getter=isFinishing) BOOL finishing;
@property(nonatomic, readonly, getter=isCancelled) BOOL cancelled;
@property(nonatomic, readonly, copy) NSError *error;
- (void)finish;
- (void)cancel;
@end

@protocol SFSpeechRecognitionTaskDelegate <NSObject>
@optional
- (void)speechRecognitionTaskFinishedReadingAudio:(SFSpeechRecognitionTask *)task;
- (void)speechRecognitionTask:(SFSpeechRecognitionTask *)task didFinishRecognition:(SFSpeechRecognitionResult *)result;
- (void)speechRecognitionTask:(SFSpeechRecognitionTask *)task didFinishSuccessfully:(BOOL)successfully;
- (void)speechRecognitionTaskWasCancelled:(SFSpeechRecognitionTask *)task;
@end

@protocol SFSpeechRecognizerDelegate <NSObject>
@optional
- (void)speechRecognizer:(SFSpeechRecognizer *)speechRecognizer availabilityDidChange:(BOOL)available;
@end

@interface SFSpeechRecognizer : NSObject
+ (NSSet<NSLocale *> *)supportedLocales;
+ (SFSpeechRecognizerAuthorizationStatus)authorizationStatus;
+ (void)requestAuthorization:(void (^)(SFSpeechRecognizerAuthorizationStatus))handler;
- (instancetype)initWithLocale:(NSLocale *)locale;
@property(nonatomic, readonly, copy) NSLocale *locale;
@property(nonatomic, readonly, getter=isAvailable) BOOL available;
@property(nonatomic) BOOL supportsOnDeviceRecognition;
@property(nonatomic, weak) id<SFSpeechRecognizerDelegate> delegate;
@property(nonatomic) SFSpeechRecognitionTaskHint defaultTaskHint;
@property(nonatomic, retain) NSOperationQueue *queue;
- (SFSpeechRecognitionTask *)recognitionTaskWithRequest:(SFSpeechRecognitionRequest *)request
                                         resultHandler:(void (^)(SFSpeechRecognitionResult *, NSError *))handler;
- (SFSpeechRecognitionTask *)recognitionTaskWithRequest:(SFSpeechRecognitionRequest *)request
                                              delegate:(id<SFSpeechRecognitionTaskDelegate>)delegate;
@end
