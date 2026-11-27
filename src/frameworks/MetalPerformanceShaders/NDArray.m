/* SPDX-License-Identifier: MIT */
#import <MetalPerformanceShaders/MetalPerformanceShaders.h>
#include <stdint.h>
#include <string.h>

enum { MineNDArrayMaxRank = 16 };
typedef struct {
    NSUInteger rank, elementSize, count;
    NSUInteger extents[MineNDArrayMaxRank];  // Fastest-changing dimension first.
} MineNDArrayLayout;

static BOOL layoutForShape(MPSShape *shape, MPSDataType dataType, MineNDArrayLayout *layout) {
    if (![shape isKindOfClass:NSArray.class] || shape.count > MineNDArrayMaxRank) return NO;
    if (dataType != MPSDataTypeFloat32 && dataType != MPSDataTypeFloat16) return NO;
    *layout = (MineNDArrayLayout){.rank=shape.count, .elementSize=dataType==MPSDataTypeFloat32 ? 4 : 2, .count=1};
    for (NSUInteger d=0; d<layout->rank; ++d) {
        NSNumber *number = shape[layout->rank-1-d];
        if (![number isKindOfClass:NSNumber.class]) return NO;
        double value = number.doubleValue;
        if (!(value >= 1 && value <= INT32_MAX)) return NO;
        NSUInteger extent = (NSUInteger)value;
        if ((double)extent != value || layout->count > SIZE_MAX / layout->elementSize / extent) return NO;
        layout->extents[d] = extent;
        layout->count *= extent;
    }
    return YES;
}

static void invalid(NSString *reason) {
    [[NSException exceptionWithName:NSInvalidArgumentException reason:reason userInfo:nil] raise];
}

@implementation MPSNDArrayDescriptor {
    MPSShape *_shape;
    MPSDataType _dataType;
}
@synthesize dataType = _dataType;
+ (instancetype)descriptorWithDataType:(MPSDataType)dataType shape:(MPSShape *)shape {
    MineNDArrayLayout layout;
    if (!layoutForShape(shape,dataType,&layout)) return nil;
    MPSNDArrayDescriptor *descriptor = [[[self alloc] init] autorelease];
    descriptor->_shape = [shape copy];
    descriptor->_dataType = dataType;
    return descriptor;
}
- (MPSShape *)getShape { return _shape; }
- (NSUInteger)numberOfDimensions { return _shape.count; }
- (void)dealloc { [_shape release]; [super dealloc]; }
@end

static BOOL validStrides(const MineNDArrayLayout *layout, const NSInteger *strides) {
    NSInteger lowest = 0, highest = 0;
    for (NSUInteger d=0; d<layout->rank; ++d) {
        NSInteger span;
        if (__builtin_mul_overflow((NSInteger)(layout->extents[d]-1),strides[d],&span)) return NO;
        NSInteger *bound = span < 0 ? &lowest : &highest;
        if (__builtin_add_overflow(*bound,span,bound)) return NO;
    }
    return highest <= INTPTR_MAX-(NSInteger)(layout->elementSize-1);
}

static void transfer(const MineNDArrayLayout *layout, unsigned char *packed, void *bytes,
                     const NSInteger *strides, BOOL upload) {
    if (!bytes) { invalid(@"MPSNDArray transfer requires storage"); return; }
    NSUInteger size = layout->elementSize;
    if (!strides || !layout->rank) {
        if (upload) memcpy(packed,bytes,size*layout->count);
        else memcpy(bytes,packed,size*layout->count);
        return;
    }
    if (!validStrides(layout,strides)) { invalid(@"MPSNDArray byte strides overflow"); return; }
    NSUInteger row = layout->extents[0];
    for (NSUInteger i=0; i<layout->count/row; ++i) {
        NSUInteger index = i;
        NSInteger offset = 0;
        for (NSUInteger d=1; d<layout->rank; ++d) {
            offset += (NSInteger)(index%layout->extents[d])*strides[d];
            index /= layout->extents[d];
        }
        unsigned char *external = (unsigned char *)bytes+offset;
        if (strides[0] == (NSInteger)size) {
            if (upload) memcpy(packed,external,row*size);
            else memcpy(external,packed,row*size);
            packed += row*size;
            continue;
        }
        for (NSUInteger c=0; c<row; ++c) {
            unsigned char *element = external+(NSInteger)c*strides[0];
            if (upload) memcpy(packed,element,size);
            else memcpy(element,packed,size);
            packed += size;
        }
    }
}

@implementation MPSNDArray {
    id<MTLDevice> _device;
    MPSNDArrayDescriptor *_descriptor;
    MTLBuffer *_buffer;
    MineNDArrayLayout _layout;
}
@synthesize device = _device;
- (instancetype)initWithDevice:(id<MTLDevice>)device descriptor:(MPSNDArrayDescriptor *)descriptor {
    if (!(self=[super init])) return nil;
    if (!device || ![descriptor isKindOfClass:MPSNDArrayDescriptor.class] ||
        !layoutForShape([descriptor getShape],descriptor.dataType,&_layout)) {
        [self release];
        return nil;
    }
    NSUInteger bytes = _layout.count*_layout.elementSize;
    // The Vulkan buffer allocator requires a four-byte backing extent.
    // Array shape and transfers still expose only the logical element bytes.
    if (bytes > SIZE_MAX-3) { [self release]; return nil; }
    _buffer = [device newBufferWithLength:(bytes+3)&~(NSUInteger)3 options:MTLResourceStorageModeShared];
    if (!_buffer.contents) { [self release]; return nil; }
    _device = [device retain];
    _descriptor = [descriptor retain];
    return self;
}
- (MPSDataType)dataType { return _descriptor.dataType; }
- (NSUInteger)numberOfDimensions { return _layout.rank; }
- (MPSShape *)mineGraphShape { return [_descriptor getShape]; }
- (void *)mineGraphPackedBytes { return _buffer.contents; }
- (void)readBytes:(void *)buffer strideBytes:(NSInteger *)strides {
    transfer(&_layout,_buffer.contents,buffer,strides,NO);
}
- (void)writeBytes:(const void *)buffer strideBytes:(NSInteger *)strides {
    transfer(&_layout,_buffer.contents,(void *)buffer,strides,YES);
}
- (void)dealloc { [_buffer release]; [_descriptor release]; [_device release]; [super dealloc]; }
@end
