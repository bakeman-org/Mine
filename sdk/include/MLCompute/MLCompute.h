/* SPDX-License-Identifier: MIT -- independently written documented MLCompute data/device slice. */
#pragma once
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <stdint.h>
typedef int32_t MLCDeviceType;
enum {
    MLCDeviceTypeCPU = 0,
    MLCDeviceTypeGPU = 1,
    MLCDeviceTypeAny = 2,
    MLCDeviceTypeANE = 3,
    MLCDeviceTypeCount = 4
};
typedef int32_t MLCDataType;
enum {
    MLCDataTypeInvalid = 0,
    MLCDataTypeFloat32 = 1,
    MLCDataTypeFloat16 = 3,
    MLCDataTypeBoolean = 4,
    MLCDataTypeInt64 = 5,
    MLCDataTypeInt32 = 7,
    MLCDataTypeInt8 = 8,
    MLCDataTypeUInt8 = 9,
    MLCDataTypeCount = 10
};
@interface MLCDevice : NSObject <NSCopying> {
    MLCDeviceType _type, _actualDeviceType;
    NSArray *_gpuDevices;
}
@property(readonly) MLCDeviceType type, actualDeviceType;
@property(readonly, copy) NSArray *gpuDevices;
+ (instancetype)cpuDevice;
+ (instancetype)gpuDevice;
+ (instancetype)aneDevice;
+ (instancetype)deviceWithType:(MLCDeviceType)type;
+ (instancetype)deviceWithType:(MLCDeviceType)type selectsMultipleComputeDevices:(BOOL)multiple;
+ (instancetype)deviceWithGPUDevices:(NSArray *)devices;
@end
@interface MLCTensorDescriptor : NSObject <NSCopying> {
    MLCDataType _dataType;
    NSArray *_shape, *_stride;
    NSUInteger _tensorAllocationSizeInBytes;
}
@property(readonly) MLCDataType dataType;
@property(readonly) NSUInteger dimensionCount, tensorAllocationSizeInBytes;
@property(readonly, copy) NSArray *shape, *stride, *sequenceLengths, *batchSizePerSequenceStep;
@property(readonly) BOOL sortedSequences;
+ (NSUInteger)maxTensorDimensions;
+ (instancetype)descriptorWithShape:(NSArray *)shape dataType:(MLCDataType)type;
+ (instancetype)descriptorWithWidth:(NSUInteger)width
                             height:(NSUInteger)height
                featureChannelCount:(NSUInteger)channels
                          batchSize:(NSUInteger)batch;
+ (instancetype)descriptorWithWidth:(NSUInteger)width
                             height:(NSUInteger)height
                featureChannelCount:(NSUInteger)channels
                          batchSize:(NSUInteger)batch
                           dataType:(MLCDataType)type;
+ (instancetype)convolutionWeightsDescriptorWithInputFeatureChannelCount:(NSUInteger)input
                                               outputFeatureChannelCount:(NSUInteger)output
                                                                dataType:(MLCDataType)type;
+ (instancetype)convolutionWeightsDescriptorWithWidth:(NSUInteger)width
                                               height:(NSUInteger)height
                             inputFeatureChannelCount:(NSUInteger)input
                            outputFeatureChannelCount:(NSUInteger)output
                                             dataType:(MLCDataType)type;
+ (instancetype)convolutionBiasesDescriptorWithFeatureChannelCount:(NSUInteger)channels
                                                          dataType:(MLCDataType)type;
@end
@interface MLCTensorData : NSObject {
    void *_bytes;
    NSUInteger _length;
    void (^_deallocator)(void *, NSUInteger);
}
@property(readonly) void *bytes;
@property(readonly) NSUInteger length;
+ (instancetype)dataWithBytesNoCopy:(void *)bytes length:(NSUInteger)length;
+ (instancetype)dataWithBytesNoCopy:(void *)bytes
                             length:(NSUInteger)length
                        deallocator:(void (^)(void *, NSUInteger))deallocator;
+ (instancetype)dataWithImmutableBytesNoCopy:(const void *)bytes length:(NSUInteger)length;
@end
