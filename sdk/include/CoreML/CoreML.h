/* SPDX-License-Identifier: MIT -- original Mine public Core ML interfaces. */
#pragma once
#import <Foundation/Foundation.h>
#import <CoreVideo/CoreVideo.h>

typedef enum __attribute__((enum_extensibility(open))) MLFeatureType : NSInteger {
    MLFeatureTypeInvalid=0, MLFeatureTypeInt64=1, MLFeatureTypeDouble=2,
    MLFeatureTypeString=3, MLFeatureTypeImage=4, MLFeatureTypeMultiArray=5,
    MLFeatureTypeDictionary=6, MLFeatureTypeSequence=7, MLFeatureTypeState=8
} MLFeatureType;
typedef enum __attribute__((enum_extensibility(open))) MLMultiArrayDataType : NSInteger {
    MLMultiArrayDataTypeDouble=0x10040, MLMultiArrayDataTypeFloat64=0x10040,
    MLMultiArrayDataTypeFloat32=0x10020, MLMultiArrayDataTypeFloat=0x10020,
    MLMultiArrayDataTypeFloat16=0x10010, MLMultiArrayDataTypeInt32=0x20020,
    MLMultiArrayDataTypeInt8=0x20008
} MLMultiArrayDataType;
typedef enum __attribute__((enum_extensibility(open))) MLComputeUnits : NSInteger {
    MLComputeUnitsCPUOnly=0, MLComputeUnitsCPUAndGPU=1, MLComputeUnitsAll=2,
    MLComputeUnitsCPUAndNeuralEngine=3
} MLComputeUnits;
typedef enum __attribute__((enum_extensibility(open))) MLModelError : NSInteger {
    MLModelErrorGeneric=0, MLModelErrorFeatureType=1, MLModelErrorIO=3,
    MLModelErrorCustomLayer=4, MLModelErrorCustomModel=5,
    MLModelErrorUpdate=6, MLModelErrorParameters=7, MLModelErrorPredictionCancelled=11
} MLModelError;
FOUNDATION_EXPORT NSString *const MLModelErrorDomain;
FOUNDATION_EXPORT NSString *const MLModelDescriptionKey;
FOUNDATION_EXPORT NSString *const MLModelVersionStringKey;
FOUNDATION_EXPORT NSString *const MLModelAuthorKey;
FOUNDATION_EXPORT NSString *const MLModelLicenseKey;
FOUNDATION_EXPORT NSString *const MLModelCreatorDefinedKey;

@interface MLMultiArray : NSObject <NSSecureCoding>
- (instancetype)initWithShape:(NSArray<NSNumber *> *)shape dataType:(MLMultiArrayDataType)type
                        error:(NSError **)error;
- (instancetype)initWithDataPointer:(void *)pointer shape:(NSArray<NSNumber *> *)shape
                          dataType:(MLMultiArrayDataType)type strides:(NSArray<NSNumber *> *)strides
                       deallocator:(void (^)(void *))deallocator error:(NSError **)error;
@property(readonly) void *dataPointer;
@property(readonly) MLMultiArrayDataType dataType;
@property(readonly,copy) NSArray<NSNumber *> *shape;
@property(readonly,copy) NSArray<NSNumber *> *strides;
@property(readonly) NSInteger count;
- (NSNumber *)objectAtIndexedSubscript:(NSInteger)index;
- (void)setObject:(NSNumber *)value atIndexedSubscript:(NSInteger)index;
- (NSNumber *)objectForKeyedSubscript:(NSArray<NSNumber *> *)indices;
- (void)setObject:(NSNumber *)value forKeyedSubscript:(NSArray<NSNumber *> *)indices;
@end

@interface MLFeatureValue : NSObject <NSCopying,NSSecureCoding>
@property(readonly) MLFeatureType type;
@property(readonly,getter=isUndefined) BOOL undefined;
@property(readonly) int64_t int64Value;
@property(readonly) double doubleValue;
@property(readonly,copy) NSString *stringValue;
@property(readonly,retain) MLMultiArray *multiArrayValue;
@property(readonly,copy) NSDictionary *dictionaryValue;
@property(readonly) CVPixelBufferRef imageBufferValue;
+ (instancetype)featureValueWithInt64:(int64_t)value;
+ (instancetype)featureValueWithDouble:(double)value;
+ (instancetype)featureValueWithString:(NSString *)value;
+ (instancetype)featureValueWithMultiArray:(MLMultiArray *)value;
+ (instancetype)featureValueWithPixelBuffer:(CVPixelBufferRef)value;
+ (instancetype)featureValueWithDictionary:(NSDictionary *)value error:(NSError **)error;
+ (instancetype)undefinedFeatureValueWithType:(MLFeatureType)type;
- (BOOL)isEqualToFeatureValue:(MLFeatureValue *)other;
@end

@protocol MLFeatureProvider <NSObject>
@property(readonly,copy) NSSet<NSString *> *featureNames;
- (MLFeatureValue *)featureValueForName:(NSString *)name;
@end
@interface MLDictionaryFeatureProvider : NSObject <MLFeatureProvider,NSSecureCoding>
- (instancetype)initWithDictionary:(NSDictionary<NSString *,id> *)dictionary error:(NSError **)error;
@property(readonly,copy) NSDictionary<NSString *,MLFeatureValue *> *dictionary;
- (MLFeatureValue *)objectForKeyedSubscript:(NSString *)name;
@end
@protocol MLBatchProvider <NSObject>
@property(readonly) NSInteger count;
- (id<MLFeatureProvider>)featuresAtIndex:(NSInteger)index;
@end
@interface MLArrayBatchProvider : NSObject <MLBatchProvider>
- (instancetype)initWithFeatureProviderArray:(NSArray<id<MLFeatureProvider>> *)array;
- (instancetype)initWithDictionary:(NSDictionary<NSString *,NSArray *> *)dictionary error:(NSError **)error;
@property(readonly,copy) NSArray<id<MLFeatureProvider>> *array;
@end

@protocol MTLDevice;
@interface MLModelConfiguration : NSObject <NSCopying,NSSecureCoding>
@property MLComputeUnits computeUnits;
@property BOOL allowLowPrecisionAccumulationOnGPU;
@property(assign) id<MTLDevice> preferredMetalDevice;
@end
@interface MLPredictionOptions : NSObject
@property BOOL usesCPUOnly;
@property(copy) NSDictionary<NSString *,id> *outputBackings;
@end

@class MLMultiArrayConstraint,MLImageConstraint,MLDictionaryConstraint;
@interface MLFeatureDescription : NSObject <NSCopying,NSSecureCoding>
@property(readonly,copy) NSString *name;
@property(readonly) MLFeatureType type;
@property(readonly,getter=isOptional) BOOL optional;
@property(readonly,retain) MLMultiArrayConstraint *multiArrayConstraint;
@property(readonly,retain) MLImageConstraint *imageConstraint;
@property(readonly,retain) MLDictionaryConstraint *dictionaryConstraint;
- (BOOL)isAllowedValue:(MLFeatureValue *)value;
@end
@interface MLMultiArrayConstraint : NSObject <NSSecureCoding>
@property(readonly,copy) NSArray<NSNumber *> *shape;
@property(readonly) MLMultiArrayDataType dataType;
@end
@interface MLImageConstraint : NSObject <NSSecureCoding>
@property(readonly) NSInteger pixelsWide;
@property(readonly) NSInteger pixelsHigh;
@property(readonly) OSType pixelFormatType;
@end
@interface MLDictionaryConstraint : NSObject <NSSecureCoding>
@property(readonly) MLFeatureType keyType;
@end
@interface MLModelDescription : NSObject <NSSecureCoding>
@property(readonly,copy) NSDictionary<NSString *,MLFeatureDescription *> *inputDescriptionsByName;
@property(readonly,copy) NSDictionary<NSString *,MLFeatureDescription *> *outputDescriptionsByName;
@property(readonly,copy) NSDictionary<NSString *,id> *metadata;
@property(readonly,copy) NSString *predictedFeatureName;
@property(readonly,copy) NSString *predictedProbabilitiesName;
@end
@interface MLModel : NSObject
@property(readonly,retain) MLModelDescription *modelDescription;
@property(readonly,copy) MLModelConfiguration *configuration;
+ (instancetype)modelWithContentsOfURL:(NSURL *)url error:(NSError **)error;
+ (instancetype)modelWithContentsOfURL:(NSURL *)url configuration:(MLModelConfiguration *)configuration
                                error:(NSError **)error;
+ (void)loadContentsOfURL:(NSURL *)url configuration:(MLModelConfiguration *)configuration
       completionHandler:(void (^)(MLModel *,NSError *))completion;
+ (NSURL *)compileModelAtURL:(NSURL *)url error:(NSError **)error;
- (id<MLFeatureProvider>)predictionFromFeatures:(id<MLFeatureProvider>)input error:(NSError **)error;
- (id<MLFeatureProvider>)predictionFromFeatures:(id<MLFeatureProvider>)input
                                      options:(MLPredictionOptions *)options error:(NSError **)error;
- (id<MLBatchProvider>)predictionsFromBatch:(id<MLBatchProvider>)batch error:(NSError **)error;
- (id<MLBatchProvider>)predictionsFromBatch:(id<MLBatchProvider>)batch
                                  options:(MLPredictionOptions *)options error:(NSError **)error;
@end
