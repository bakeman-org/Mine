/* SPDX-License-Identifier: MIT -- actual existing Metal device identity, dense descriptors,
 * borrowed bytes. */
#include <Block.h>
#import <MLCompute/MLCompute.h>
#include <limits.h>
#include <math.h>
#include <stdint.h>
@interface MLCDevice (MinePrivate)
- (id)mineInitType:(MLCDeviceType)type actual:(MLCDeviceType)actual GPUs:(NSArray *)gpus;
@end
@implementation MLCDevice
@synthesize type = _type, actualDeviceType = _actualDeviceType, gpuDevices = _gpuDevices;
- (id)init {
    [self release];
    return nil;
}
- (id)mineInitType:(MLCDeviceType)type actual:(MLCDeviceType)actual GPUs:(NSArray *)gpus {
    if ((self = [super init])) {
        _type = type;
        _actualDeviceType = actual;
        _gpuDevices = [gpus copy];
    }
    return self;
}
+ (instancetype)cpuDevice {
    return [[[self alloc] mineInitType:MLCDeviceTypeCPU actual:MLCDeviceTypeCPU
                                  GPUs:@[]] autorelease];
}
+ (instancetype)gpuDevice {
    return [self deviceWithType:MLCDeviceTypeGPU];
}
+ (instancetype)aneDevice {
    return nil;
}
+ (instancetype)deviceWithType:(MLCDeviceType)type {
    return [self deviceWithType:type selectsMultipleComputeDevices:NO];
}
+ (instancetype)deviceWithType:(MLCDeviceType)type selectsMultipleComputeDevices:(BOOL)multiple {
    if (type == MLCDeviceTypeCPU)
        return [self cpuDevice];
    if (type != MLCDeviceTypeGPU && type != MLCDeviceTypeAny)
        return nil;
    // Reuse Mine's real selected Metal backend. Its current public enumeration exposes one default
    // device.
    id<MTLDevice> metal = MTLCreateSystemDefaultDevice();
    if (metal) {
        MLCDevice *device = [[[self alloc] mineInitType:type
                                                 actual:MLCDeviceTypeGPU
                                                   GPUs:@[ metal ]] autorelease];
        [(id)metal release];
        return device;
    }
    if (type == MLCDeviceTypeGPU)
        return nil;
    return [[[self alloc] mineInitType:type actual:MLCDeviceTypeCPU GPUs:@[]] autorelease];
}
+ (instancetype)deviceWithGPUDevices:(NSArray *)devices {
    if (![devices isKindOfClass:NSArray.class] || !devices.count)
        return nil;
    for (id metal in devices)
        if (![metal conformsToProtocol:@protocol(MTLDevice)])
            return nil;
    return [[[self alloc] mineInitType:MLCDeviceTypeGPU actual:MLCDeviceTypeGPU
                                  GPUs:devices] autorelease];
}
- (id)copyWithZone:(NSZone *)zone {
    return [self retain];
}
- (void)dealloc {
    [_gpuDevices release];
    [super dealloc];
}
@end

static NSUInteger elementBytes(MLCDataType type) {
    switch (type) {
    case MLCDataTypeFloat32:
    case MLCDataTypeInt32:
        return 4;
    case MLCDataTypeFloat16:
        return 2;
    case MLCDataTypeInt64:
        return 8;
    case MLCDataTypeBoolean:
    case MLCDataTypeInt8:
    case MLCDataTypeUInt8:
        return 1;
    default:
        return 0;
    }
}
@implementation MLCTensorDescriptor
@synthesize dataType = _dataType, shape = _shape, stride = _stride,
            tensorAllocationSizeInBytes = _tensorAllocationSizeInBytes;
- (id)init {
    [self release];
    return nil;
}
+ (NSUInteger)maxTensorDimensions {
    return 4;
} // Dense rank1...4 is this declared initial profile.
+ (instancetype)descriptorWithShape:(NSArray *)shape dataType:(MLCDataType)type {
    if (![shape isKindOfClass:NSArray.class])
        return nil;
    NSUInteger bytes = elementBytes(type), rank = shape.count;
    if (!rank || rank > [self maxTensorDimensions] || !bytes)
        return nil;
    NSUInteger dimensions[4], strides[4];
    for (NSUInteger i = 0; i < rank; i++) {
        id n = [shape objectAtIndex:i];
        if (![n isKindOfClass:NSNumber.class])
            return nil;
        double value = [n doubleValue];
        if (!isfinite(value) || value < 1 || value > INT32_MAX || floor(value) != value)
            return nil;
        dimensions[i] = (NSUInteger)value;
    }
    for (NSUInteger i = rank; i > 0; i--) {
        strides[i - 1] = bytes;
        if (dimensions[i - 1] > NSUIntegerMax / bytes)
            return nil;
        bytes *= dimensions[i - 1];
    }
    MLCTensorDescriptor *d = [self alloc];
    if (!(d = [d initDense]))
        return nil;
    NSMutableArray *clean = [NSMutableArray arrayWithCapacity:rank],
                   *stride = [NSMutableArray arrayWithCapacity:rank];
    for (NSUInteger i = 0; i < rank; i++) {
        [clean addObject:@(dimensions[i])];
        [stride addObject:@(strides[i])];
    }
    d->_shape = [clean copy];
    d->_stride = [stride copy];
    d->_dataType = type;
    d->_tensorAllocationSizeInBytes = bytes;
    return [d autorelease];
}
- (id)initDense {
    return [super init];
}
+ (instancetype)descriptorWithWidth:(NSUInteger)w
                             height:(NSUInteger)h
                featureChannelCount:(NSUInteger)c
                          batchSize:(NSUInteger)n {
    return [self descriptorWithWidth:w
                              height:h
                 featureChannelCount:c
                           batchSize:n
                            dataType:MLCDataTypeFloat32];
}
+ (instancetype)descriptorWithWidth:(NSUInteger)w
                             height:(NSUInteger)h
                featureChannelCount:(NSUInteger)c
                          batchSize:(NSUInteger)n
                           dataType:(MLCDataType)t {
    return [self descriptorWithShape:@[ @(n), @(c), @(h), @(w) ] dataType:t];
}
+ (instancetype)convolutionWeightsDescriptorWithInputFeatureChannelCount:(NSUInteger)i
                                               outputFeatureChannelCount:(NSUInteger)o
                                                                dataType:(MLCDataType)t {
    return [self convolutionWeightsDescriptorWithWidth:1
                                                height:1
                              inputFeatureChannelCount:i
                             outputFeatureChannelCount:o
                                              dataType:t];
}
+ (instancetype)convolutionWeightsDescriptorWithWidth:(NSUInteger)w
                                               height:(NSUInteger)h
                             inputFeatureChannelCount:(NSUInteger)i
                            outputFeatureChannelCount:(NSUInteger)o
                                             dataType:(MLCDataType)t {
    return [self descriptorWithShape:@[ @(o), @(i), @(h), @(w) ] dataType:t];
}
+ (instancetype)convolutionBiasesDescriptorWithFeatureChannelCount:(NSUInteger)c
                                                          dataType:(MLCDataType)t {
    return [self descriptorWithShape:@[ @(c) ] dataType:t];
}
- (NSUInteger)dimensionCount {
    return _shape.count;
}
- (NSArray *)sequenceLengths {
    return nil;
}
- (NSArray *)batchSizePerSequenceStep {
    return nil;
}
- (BOOL)sortedSequences {
    return NO;
}
- (id)copyWithZone:(NSZone *)zone {
    return [self retain];
}
- (void)dealloc {
    [_shape release];
    [_stride release];
    [super dealloc];
}
@end

@implementation MLCTensorData
@synthesize bytes = _bytes, length = _length;
- (id)init {
    [self release];
    return nil;
}
+ (instancetype)dataWithBytesNoCopy:(void *)bytes length:(NSUInteger)length {
    return [self dataWithBytesNoCopy:bytes length:length deallocator:nil];
}
+ (instancetype)dataWithImmutableBytesNoCopy:(const void *)bytes length:(NSUInteger)length {
    return [self dataWithBytesNoCopy:(void *)bytes length:length deallocator:nil];
}
+ (instancetype)dataWithBytesNoCopy:(void *)bytes
                             length:(NSUInteger)length
                        deallocator:(void (^)(void *, NSUInteger))deallocator {
    if (!bytes) {
        [[NSException exceptionWithName:NSInvalidArgumentException
                                 reason:@"MLCTensorData requires a valid caller-owned byte pointer"
                               userInfo:nil] raise];
        return nil;
    }
    MLCTensorData *data = [self alloc];
    if (!(data = [data initBorrowed]))
        return nil;
    data->_bytes = bytes;
    data->_length = length;
    data->_deallocator = deallocator ? Block_copy(deallocator) : nil;
    return [data autorelease];
}
- (id)initBorrowed {
    return [super init];
}
- (void)dealloc {
    if (_deallocator) {
        _deallocator(_bytes, _length);
        Block_release(_deallocator);
    }
    [super dealloc];
}
@end
