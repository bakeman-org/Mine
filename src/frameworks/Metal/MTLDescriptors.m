/* SPDX-License-Identifier: MIT -- Metal descriptor objects used by Helium and later ABI slices. */
#import <Metal/Metal.h>
#include "ResourceOptions.h"
#include "FunctionConstants.h"
#include <string.h>

@implementation MTLHeapDescriptor
@synthesize size=_size, storageMode=_storageMode, cpuCacheMode=_cpuCacheMode,
            hazardTrackingMode=_hazardTrackingMode,
            type=_type, sparsePageSize=_sparsePageSize;
- (instancetype)init {
    if ((self=[super init])) {
        _storageMode=MTLStorageModePrivate;
        _sparsePageSize=MTLSparsePageSize16;
    }
    return self;
}
- (MTLResourceOptions)resourceOptions {
    return _resourceOptions|mineMetalOptions(_storageMode,_cpuCacheMode,_hazardTrackingMode);
}
- (void)setResourceOptions:(MTLResourceOptions)options {
    const NSUInteger known=MTLResourceCPUCacheModeMask|MTLResourceStorageModeMask|MTLResourceHazardTrackingModeMask;
    // Preserve unknown bits so newHeapWithDescriptor rejects them rather than
    // silently changing an unsupported request into an accepted one.
    _resourceOptions=options&~known;
    _storageMode=(options&MTLResourceStorageModeMask)>>MTLResourceStorageModeShift;
    _cpuCacheMode=(options&MTLResourceCPUCacheModeMask)>>MTLResourceCPUCacheModeShift;
    _hazardTrackingMode=(options&MTLResourceHazardTrackingModeMask)>>MTLResourceHazardTrackingModeShift;
}
- (id)copyWithZone:(NSZone *)zone {
    MTLHeapDescriptor *copy=[[[self class] allocWithZone:zone] init];
    copy->_size=_size; copy->_storageMode=_storageMode; copy->_cpuCacheMode=_cpuCacheMode;
    copy->_hazardTrackingMode=_hazardTrackingMode; copy->_resourceOptions=_resourceOptions;
    copy->_type=_type; copy->_sparsePageSize=_sparsePageSize;
    return copy;
}
@end

@implementation MTLLinkedFunctions
@synthesize functions=_functions, binaryFunctions=_binaryFunctions, privateFunctions=_privateFunctions, groups=_groups;
- (id)copyWithZone:(NSZone *)zone {
    MTLLinkedFunctions *copy=[[[self class] allocWithZone:zone] init];
    copy.functions=_functions; copy.binaryFunctions=_binaryFunctions;
    copy.privateFunctions=_privateFunctions; copy.groups=_groups;
    return copy;
}
- (void)dealloc {
    [_functions release]; [_binaryFunctions release]; [_privateFunctions release]; [_groups release];
    [super dealloc];
}
@end

@implementation MTLFunctionConstantValues {
    NSMutableDictionary *_indexedConstants,*_namedConstants;
}
- (instancetype)init {
    if ((self=[super init])) {
        _indexedConstants=[NSMutableDictionary new];
        _namedConstants=[NSMutableDictionary new];
    }
    return self;
}
- (NSUInteger)mineConstantCount {
    @synchronized(self) { return _indexedConstants.count+_namedConstants.count; }
}
static mine_shader_constant constantRecord(const void *value,MTLDataType type) {
    size_t bytes=type<=UINT32_MAX?mine_shader_constant_type_size((uint32_t)type):0;
    if (!value || !bytes) [NSException raise:NSInvalidArgumentException format:@"A function constant requires a scalar/vector value and matching Metal data type"];
    mine_shader_constant record={0};
    record.struct_size=sizeof(record);record.abi_version=MINE_SHADER_CONSTANT_ABI;
    record.data_type=(uint32_t)type;record.byte_count=(uint32_t)bytes;
    memcpy(record.value,value,bytes);
    return record;
}
- (void)setConstantValue:(const void *)value type:(MTLDataType)type atIndex:(NSUInteger)index {
    if (index>65535) [NSException raise:NSInvalidArgumentException format:@"A function constant index exceeds 65535"];
    mine_shader_constant record=constantRecord(value,type);record.index=(uint32_t)index;
    NSData *bytes=[NSData dataWithBytes:&record length:sizeof(record)];
    @synchronized(self) { [_indexedConstants setObject:bytes forKey:@(index)]; }
}
- (void)setConstantValues:(const void *)values type:(MTLDataType)type withRange:(NSRange)range {
    if (!range.length) return;
    if (range.location>65535 || range.length>65536-range.location)
        [NSException raise:NSInvalidArgumentException format:@"A function constant range exceeds 65535"];
    size_t stride=type<=UINT32_MAX?mine_shader_constant_type_size((uint32_t)type):0;
    if (!values || !stride) [NSException raise:NSInvalidArgumentException format:@"A function constant range requires scalar/vector values"];
    @synchronized(self) {
        for (NSUInteger index=0;index<range.length;++index)
            [self setConstantValue:(const uint8_t *)values+stride*index type:type atIndex:range.location+index];
    }
}
- (void)setConstantValue:(const void *)value type:(MTLDataType)type withName:(NSString *)name {
    mine_shader_constant record=constantRecord(value,type);
    if (![name isKindOfClass:NSString.class] || !name.length ||
        [name lengthOfBytesUsingEncoding:NSUTF8StringEncoding]>=sizeof(record.name))
        [NSException raise:NSInvalidArgumentException format:@"A function constant requires a representable nonempty name"];
    record.flags=MINE_SHADER_CONSTANT_NAMED;
    strcpy(record.name,name.UTF8String);
    NSData *bytes=[NSData dataWithBytes:&record length:sizeof(record)];
    @synchronized(self) { [_namedConstants setObject:bytes forKey:name]; }
}
- (NSData *)mineConstantData {
    @synchronized(self) {
        NSMutableData *data=[NSMutableData data];
        for (id key in [[_indexedConstants allKeys] sortedArrayUsingSelector:@selector(compare:)])
            [data appendData:[_indexedConstants objectForKey:key]];
        for (id key in [[_namedConstants allKeys] sortedArrayUsingSelector:@selector(compare:)])
            [data appendData:[_namedConstants objectForKey:key]];
        return [[data copy] autorelease];
    }
}
- (void)reset {
    @synchronized(self) { [_indexedConstants removeAllObjects];[_namedConstants removeAllObjects]; }
}
- (id)copyWithZone:(NSZone *)zone {
    MTLFunctionConstantValues *copy=[[[self class] allocWithZone:zone] init];
    @synchronized(self) {
        [copy->_indexedConstants release];copy->_indexedConstants=[_indexedConstants mutableCopy];
        [copy->_namedConstants release];copy->_namedConstants=[_namedConstants mutableCopy];
    }
    return copy;
}
- (void)dealloc { [_indexedConstants release];[_namedConstants release];[super dealloc]; }
@end

@implementation MTLFunctionDescriptor
@synthesize name=_name, specializedName=_specializedName, constantValues=_constantValues,
            linkedFunctions=_linkedFunctions, options=_options;
+ (instancetype)functionDescriptor { return [[[self alloc] init] autorelease]; }
- (id)copyWithZone:(NSZone *)zone {
    MTLFunctionDescriptor *copy=[[[self class] allocWithZone:zone] init];
    copy.name=_name; copy.specializedName=_specializedName;
    copy.constantValues=_constantValues; copy.linkedFunctions=_linkedFunctions; copy.options=_options;
    return copy;
}
- (void)dealloc {
    [_name release]; [_specializedName release]; [_constantValues release]; [_linkedFunctions release];
    [super dealloc];
}
@end

@implementation MTLComputePipelineDescriptor
@synthesize label=_label, computeFunction=_computeFunction, linkedFunctions=_linkedFunctions,
            stageInputDescriptor=_stageInputDescriptor, preloadedLibraries=_preloadedLibraries, binaryArchives=_binaryArchives,
            threadGroupSizeIsMultipleOfThreadExecutionWidth=_threadGroupSizeIsMultipleOfThreadExecutionWidth,
            supportIndirectCommandBuffers=_supportIndirectCommandBuffers,
            maxTotalThreadsPerThreadgroup=_maxTotalThreadsPerThreadgroup;
- (void)reset {
    self.label=nil; self.computeFunction=nil; self.linkedFunctions=nil; self.stageInputDescriptor=nil; self.preloadedLibraries=nil;
    self.binaryArchives=nil;
    _threadGroupSizeIsMultipleOfThreadExecutionWidth=NO; _maxTotalThreadsPerThreadgroup=0;
    _supportIndirectCommandBuffers=NO;
}
- (id)copyWithZone:(NSZone *)zone {
    MTLComputePipelineDescriptor *copy=[[[self class] allocWithZone:zone] init];
    copy.label=_label; copy.computeFunction=_computeFunction; copy.linkedFunctions=_linkedFunctions;
    copy.stageInputDescriptor=_stageInputDescriptor; copy.preloadedLibraries=_preloadedLibraries;
    copy.binaryArchives=_binaryArchives;
    copy.threadGroupSizeIsMultipleOfThreadExecutionWidth=_threadGroupSizeIsMultipleOfThreadExecutionWidth;
    copy.supportIndirectCommandBuffers=_supportIndirectCommandBuffers;
    copy.maxTotalThreadsPerThreadgroup=_maxTotalThreadsPerThreadgroup;
    return copy;
}
- (void)dealloc {
    [_label release]; [_computeFunction release]; [_linkedFunctions release]; [_stageInputDescriptor release];
    [_preloadedLibraries release]; [_binaryArchives release];
    [super dealloc];
}
@end

@implementation MTLArgumentDescriptor
@synthesize dataType=_dataType, index=_index, arrayLength=_arrayLength, access=_access,
            textureType=_textureType, constantBlockAlignment=_constantBlockAlignment;
+ (instancetype)argumentDescriptor { return [[[self alloc] init] autorelease]; }
- (instancetype)init {
    if ((self=[super init])) _arrayLength=1;
    return self;
}
- (id)copyWithZone:(NSZone *)zone {
    MTLArgumentDescriptor *copy=[[[self class] allocWithZone:zone] init];
    copy.dataType=_dataType; copy.index=_index; copy.arrayLength=_arrayLength; copy.access=_access;
    copy.textureType=_textureType; copy.constantBlockAlignment=_constantBlockAlignment;
    return copy;
}
@end

@implementation MTLBinaryArchiveDescriptor {
    NSURL *_url;
}
@synthesize url = _url;
- (id)copyWithZone:(NSZone *)zone {
    MTLBinaryArchiveDescriptor *copy = [[[self class] allocWithZone:zone] init];
    copy.url = _url;
    return copy;
}
- (void)dealloc {
    [_url release];
    [super dealloc];
}
@end


@implementation MTLStageInputOutputDescriptor
@synthesize attributes=_attributes, bufferLayouts=_bufferLayouts,
            indexType=_indexType, indexBufferDeclarations=_indexBufferDeclarations;
+ (instancetype)stageInputOutputDescriptor { return [[self alloc] init]; }
- (NSUInteger)indexOfAttributeWithSemantic:(id)semantic index:(NSUInteger)index {
    (void)semantic; (void)index; return NSNotFound;
}
- (NSUInteger)indexOfBufferBindingWithName:(id)name {
    (void)name; return NSNotFound;
}
@end

@implementation MTLCommandQueueDescriptor
@end
@implementation MTLBlitPassDescriptor
@end
@implementation MTLComputePassDescriptor
@end
@implementation MTLCounterSampleBufferDescriptor
@end
@implementation MTLLogStateDescriptor
@end

NSString * const MTLCommonCounterTimestamp = @"timestamp";
NSString * const MTLCommonCounterSetTimestamp = @"timestamp_set";
