/* SPDX-License-Identifier: MIT -- MetricKit public API surface. */
#pragma once
#import <Foundation/Foundation.h>

@interface MXMetaData : NSObject <NSSecureCoding>
@property (readonly, strong, nonnull) NSString *regionFormat;
@property (readonly, strong, nonnull) NSString *osVersion;
@property (readonly, strong, nonnull) NSString *deviceType;
@property (readonly, strong, nonnull) NSString *applicationBuildVersion;
@property (readonly, strong, nonnull) NSString *platformArchitecture;
@property (readonly) BOOL lowPowerModeEnabled;
@property (readonly) BOOL isTestFlightApp;
@property (readonly) pid_t pid;
- (NSData *)JSONRepresentation;
- (NSDictionary *)dictionaryRepresentation;
@end

@interface MXMetric : NSObject <NSSecureCoding>
- (NSData *)JSONRepresentation;
- (NSDictionary *)dictionaryRepresentation;
@end

@interface MXAverage<UnitType : NSUnit *> : NSObject <NSSecureCoding>
@property (readonly, strong, nonnull) NSMeasurement<UnitType> *averageMeasurement;
@property (readonly) NSInteger sampleCount;
@property (readonly) double standardDeviation;
@end

@interface MXCPUMetric : MXMetric
@property (readonly, strong, nonnull) NSMeasurement<NSUnitDuration *> *cumulativeCPUTime;
@property (readonly, strong, nonnull) NSMeasurement<NSUnit *> *cumulativeCPUInstructions;
@end

@interface MXMemoryMetric : MXMetric
@property (readonly, strong, nonnull) NSMeasurement<NSUnitInformationStorage *> *peakMemoryUsage;
@property (readonly, strong, nonnull) MXAverage<NSUnitInformationStorage *> *averageSuspendedMemory;
@end

@interface MXDiskIOMetric : MXMetric
@property (readonly, strong, nonnull) NSMeasurement<NSUnitInformationStorage *> *cumulativeLogicalWrites;
@end

@interface MXAppRunTimeMetric : MXMetric
@property (readonly, strong, nonnull) NSMeasurement<NSUnitDuration *> *cumulativeForegroundTime;
@property (readonly, strong, nonnull) NSMeasurement<NSUnitDuration *> *cumulativeBackgroundTime;
@property (readonly, strong, nonnull) NSMeasurement<NSUnitDuration *> *cumulativeBackgroundAudioTime;
@property (readonly, strong, nonnull) NSMeasurement<NSUnitDuration *> *cumulativeBackgroundLocationTime;
@end

@interface MXAppLaunchMetric : MXMetric
@property (readonly, strong, nonnull) NSMeasurement<NSUnitDuration *> *histogrammedTimeToFirstDrawAverage;
@property (readonly, strong, nonnull) NSMeasurement<NSUnitDuration *> *histogrammedApplicationResumeTimeAverage;
@end

@interface MXMetricPayload : NSObject <NSSecureCoding>
@property (readonly, strong, nonnull) NSString *latestApplicationVersion;
@property (readonly) BOOL includesMultipleApplicationVersions;
@property (readonly, strong, nonnull) NSDate *timeStampBegin;
@property (readonly, strong, nonnull) NSDate *timeStampEnd;
@property (readonly, strong, nullable) MXCPUMetric *cpuMetrics;
@property (readonly, strong, nullable) MXMemoryMetric *memoryMetrics;
@property (readonly, strong, nullable) MXDiskIOMetric *diskIOMetrics;
@property (readonly, strong, nullable) MXAppRunTimeMetric *applicationTimeMetrics;
@property (readonly, strong, nullable) MXAppLaunchMetric *applicationLaunchMetrics;
@property (readonly, strong, nullable) MXMetaData *metaData;
- (NSData *)JSONRepresentation;
- (NSDictionary *)dictionaryRepresentation;
@end

@interface MXDiagnostic : NSObject <NSSecureCoding>
@property (readonly, strong, nonnull) MXMetaData *metaData;
@property (readonly, strong, nonnull) NSString *applicationVersion;
- (NSData *)JSONRepresentation;
- (NSDictionary *)dictionaryRepresentation;
@end

@interface MXCrashDiagnostic : MXDiagnostic
@property (readonly, strong, nullable) NSString *terminationReason;
@property (readonly, strong, nullable) NSNumber *virtualMemoryRegionInfo;
@property (readonly, strong, nullable) NSNumber *exceptionType;
@property (readonly, strong, nullable) NSNumber *exceptionCode;
@property (readonly, strong, nullable) NSNumber *signal;
@end

@interface MXDiagnosticPayload : NSObject <NSSecureCoding>
@property (readonly, strong, nonnull) NSDate *timeStampBegin;
@property (readonly, strong, nonnull) NSDate *timeStampEnd;
@property (readonly, strong, nullable) NSArray<MXCrashDiagnostic *> *crashDiagnostics;
- (NSData *)JSONRepresentation;
- (NSDictionary *)dictionaryRepresentation;
@end

@protocol MXMetricManagerSubscriber <NSObject>
@optional
- (void)didReceiveMetricPayloads:(NSArray<MXMetricPayload *> *)payloads;
- (void)didReceiveDiagnosticPayloads:(NSArray<MXDiagnosticPayload *> *)payloads;
@end

@interface MXMetricManager : NSObject
@property (class, readonly, strong) MXMetricManager *sharedManager;
@property (readonly, strong, nonnull) NSArray<MXMetricPayload *> *pastPayloads;
@property (readonly, strong, nonnull) NSArray<MXDiagnosticPayload *> *pastDiagnosticPayloads;
- (void)addSubscriber:(id<MXMetricManagerSubscriber>)subscriber;
- (void)removeSubscriber:(id<MXMetricManagerSubscriber>)subscriber;
- (MXMetricPayload *)captureCurrentPayload;
@end
