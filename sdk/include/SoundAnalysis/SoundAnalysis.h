/* SPDX-License-Identifier: MIT -- Mine's source-backed stream classification interfaces. */
#pragma once
#import <Foundation/Foundation.h>
#import <AVFAudio/AVFAudio.h>
#include <CoreMedia/CoreMedia.h>
typedef NSString *SNClassifierIdentifier;
FOUNDATION_EXPORT SNClassifierIdentifier const SNClassifierIdentifierVersion1;
FOUNDATION_EXPORT NSString *const SNErrorDomain;
typedef NSInteger SNErrorCode;
enum { SNErrorCodeUnknownError=1,SNErrorCodeOperationFailed=2,SNErrorCodeInvalidFormat=3,
       SNErrorCodeInvalidFile=4,SNErrorCodeInvalidModel=5 };
@protocol SNRequest <NSObject> @end
@protocol SNResult <NSObject> @end
@protocol SNResultsObserving <NSObject>
- (void)request:(id<SNRequest>)request didProduceResult:(id<SNResult>)result;
@optional
- (void)request:(id<SNRequest>)request didFailWithError:(NSError *)error;
- (void)requestDidComplete:(id<SNRequest>)request;
@end
@interface SNClassification:NSObject
@property(nonatomic,readonly,copy) NSString *identifier;
@property(nonatomic,readonly) double confidence;
@end
@interface SNClassificationResult:NSObject<SNResult>
@property(nonatomic,readonly) NSArray<SNClassification *> *classifications;
@property(nonatomic,readonly) CMTimeRange timeRange;
- (SNClassification *)classificationForIdentifier:(NSString *)identifier;
@end
@interface SNClassifySoundRequest:NSObject<SNRequest>
- (instancetype)initWithClassifierIdentifier:(SNClassifierIdentifier)identifier error:(NSError **)error;
@property(nonatomic) CMTime windowDuration;
@property(nonatomic) double overlapFactor;
@property(nonatomic,readonly) NSArray<NSString *> *knownClassifications;
@end
@interface SNAudioStreamAnalyzer:NSObject
- (instancetype)initWithFormat:(AVAudioFormat *)format;
- (BOOL)addRequest:(id<SNRequest>)request withObserver:(id<SNResultsObserving>)observer error:(NSError **)error;
- (void)removeRequest:(id<SNRequest>)request;
- (void)removeAllRequests;
- (void)analyzeAudioBuffer:(AVAudioPCMBuffer *)buffer atAudioFramePosition:(AVAudioFramePosition)position;
- (void)completeAnalysis;
@end
