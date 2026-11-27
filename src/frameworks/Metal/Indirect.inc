/* SPDX-License-Identifier: MIT -- CPU-recorded indirect GPU commands. */
static const MTLIndirectCommandType renderIndirectTypes=MTLIndirectCommandTypeDraw|MTLIndirectCommandTypeDrawIndexed;
static const MTLIndirectCommandType computeIndirectTypes=
    MTLIndirectCommandTypeConcurrentDispatch|MTLIndirectCommandTypeConcurrentDispatchThreads;

@implementation MTLIndirectCommandBufferDescriptor
- (id)copyWithZone:(NSZone *)zone {
    MTLIndirectCommandBufferDescriptor *copy = [[[self class] allocWithZone:zone] init];
    copy.commandTypes = self.commandTypes;
    copy.inheritBuffers = self.inheritBuffers;
    copy.inheritPipelineState = self.inheritPipelineState;
    copy.maxVertexBufferBindCount = self.maxVertexBufferBindCount;
    copy.maxFragmentBufferBindCount = self.maxFragmentBufferBindCount;
    copy.maxKernelBufferBindCount = self.maxKernelBufferBindCount;
    copy.maxKernelThreadgroupMemoryBindCount = self.maxKernelThreadgroupMemoryBindCount;
    return copy;
}
@end

@interface MineMTLIndirectRenderCommand : NSObject <MTLIndirectRenderCommand> {
@public
    id<MTLDevice> device;
    MTLIndirectCommandBufferDescriptor *descriptor;
    MTLRenderPipelineState *pipeline;
    NSMutableDictionary *vertexBuffers, *fragmentBuffers;
    MTLBuffer *indexBuffer;
    MTLPrimitiveType primitive;
    MTLIndexType indexType;
    NSUInteger first, count, instances, baseInstance, indexOffset;
    NSInteger baseVertex;
    BOOL encoded;
}
- (instancetype)initWithDevice:(id<MTLDevice>)owner descriptor:(MTLIndirectCommandBufferDescriptor *)value;
@end
@implementation MineMTLIndirectRenderCommand
- (instancetype)initWithDevice:(id<MTLDevice>)owner descriptor:(MTLIndirectCommandBufferDescriptor *)value {
    if ((self = [super init])) {
        device = [owner retain];
        descriptor = [value retain];
    }
    return self;
}
- (void)setRenderPipelineState:(MTLRenderPipelineState *)value {
    if (descriptor.inheritPipelineState ||
        (value && (![value isKindOfClass:MTLRenderPipelineState.class] || value.device != device ||
                   !value.supportIndirectCommandBuffers))) {
        metalRaise(@"Invalid pipeline state for a Metal indirect command");
        return;
    }
    @synchronized(self) {
        [value retain];
        [pipeline release];
        pipeline = value;
    }
}
- (void)setVertexBuffer:(MTLBuffer *)buffer offset:(NSUInteger)offset atIndex:(NSUInteger)index {
    if (descriptor.inheritBuffers || index >= descriptor.maxVertexBufferBindCount ||
        !validRenderBuffer(buffer, offset, device)) {
        metalRaise(@"Invalid vertex buffer binding for a Metal indirect command");
        return;
    }
    @synchronized(self) { setRenderBufferSlot(&vertexBuffers, index, buffer, offset, nil); }
}
- (void)setFragmentBuffer:(MTLBuffer *)buffer offset:(NSUInteger)offset atIndex:(NSUInteger)index {
    if (descriptor.inheritBuffers || index >= descriptor.maxFragmentBufferBindCount ||
        !validRenderBuffer(buffer, offset, device)) {
        metalRaise(@"Invalid fragment buffer binding for a Metal indirect command");
        return;
    }
    @synchronized(self) { setRenderBufferSlot(&fragmentBuffers, index, buffer, offset, nil); }
}
- (void)encode:(MTLPrimitiveType)type first:(NSUInteger)start count:(NSUInteger)length instances:(NSUInteger)number
    baseInstance:(NSUInteger)base index:(MTLBuffer *)buffer indexType:(MTLIndexType)encoding
    indexOffset:(NSUInteger)offset baseVertex:(NSInteger)vertex {
    MTLIndirectCommandType commandType = buffer ? MTLIndirectCommandTypeDrawIndexed : MTLIndirectCommandTypeDraw;
    if (!(descriptor.commandTypes & commandType) || type > MTLPrimitiveTypeTriangleStrip ||
        start > UINT32_MAX || length > UINT32_MAX || number > UINT32_MAX || base > UINT32_MAX ||
        vertex < INT32_MIN || vertex > INT32_MAX) {
        metalRaise(@"The Metal indirect descriptor or primitive range is invalid");
        return;
    }
    @synchronized(self) {
        [buffer retain];
        [indexBuffer release];
        indexBuffer = buffer;
        primitive = type;
        indexType = encoding;
        first = start;
        count = length;
        instances = number;
        baseInstance = base;
        indexOffset = offset;
        baseVertex = vertex;
        encoded = YES;
    }
}
- (void)drawPrimitives:(MTLPrimitiveType)type vertexStart:(NSUInteger)start vertexCount:(NSUInteger)length
    instanceCount:(NSUInteger)number baseInstance:(NSUInteger)base {
    [self encode:type first:start count:length instances:number baseInstance:base index:nil indexType:0 indexOffset:0 baseVertex:0];
}
- (void)drawIndexedPrimitives:(MTLPrimitiveType)type indexCount:(NSUInteger)length indexType:(MTLIndexType)encoding
    indexBuffer:(MTLBuffer *)buffer indexBufferOffset:(NSUInteger)offset instanceCount:(NSUInteger)number
    baseVertex:(NSInteger)vertex baseInstance:(NSUInteger)base {
    size_t stride = encoding == MTLIndexTypeUInt16 ? 2 : 4;
    if (!buffer || encoding > MTLIndexTypeUInt32 || !validRenderBuffer(buffer, offset, device) ||
        offset % stride || length > (buffer.length - offset) / stride) {
        metalRaise(@"Invalid index data for a Metal indirect command");
        return;
    }
    [self encode:type first:0 count:length instances:number baseInstance:base index:buffer indexType:encoding
        indexOffset:offset baseVertex:vertex];
}
- (void)reset {
    @synchronized(self) {
        [pipeline release]; pipeline = nil;
        [indexBuffer release]; indexBuffer = nil;
        [vertexBuffers removeAllObjects];
        [fragmentBuffers removeAllObjects];
        encoded = NO;
    }
}
- (void)dealloc {
    [pipeline release];
    [indexBuffer release];
    [vertexBuffers release];
    [fragmentBuffers release];
    [descriptor release];
    [device release];
    [super dealloc];
}
@end

@interface MineMTLIndirectComputeCommand : NSObject <MTLIndirectComputeCommand> {
@public
    id<MTLComputePipelineState> pipeline;
    NSMutableDictionary *buffers;
    MTLSize grid, local;
    uint32_t groupLengths[31];
    uint32_t slot;
    BOOL encoded, groupMode, barrier;
@private
    id<MTLDevice> device;
    MTLIndirectCommandBufferDescriptor *descriptor;
}
- (instancetype)initWithDevice:(id<MTLDevice>)owner descriptor:(MTLIndirectCommandBufferDescriptor *)value;
@end

@interface MineMTLIndirectCommandBuffer : NSObject <MTLIndirectCommandBuffer> {
@public MTLIndirectCommandBufferDescriptor *descriptor;
    NSMutableDictionary *commands;
    NSMutableIndexSet *computeIndexes;
}
- (instancetype)initWithDevice:(id<MTLDevice>)device descriptor:(MTLIndirectCommandBufferDescriptor *)value
    count:(NSUInteger)count options:(NSUInteger)options;
@end
@implementation MineMTLIndirectCommandBuffer
@synthesize device=_device, label=_label, size=_size, storageMode=_storageMode, cpuCacheMode=_cpuCacheMode;
- (instancetype)initWithDevice:(id<MTLDevice>)device descriptor:(MTLIndirectCommandBufferDescriptor *)value
    count:(NSUInteger)count options:(NSUInteger)options {
    if ((self = [super init])) {
        _device = [device retain];
        descriptor = [value copy];
        commands = [NSMutableDictionary new];
        if (descriptor.commandTypes&computeIndirectTypes) computeIndexes = [NSMutableIndexSet new];
        _size = count;
        _storageMode = options >> 4;
        _cpuCacheMode = options & 15;
    }
    return self;
}
- (id<MTLIndirectRenderCommand>)indirectRenderCommandAtIndex:(NSUInteger)index {
    if (computeIndexes || index >= _size) {
        metalRaise(@"Metal indirect render command requires a render buffer and a valid index");
        return nil;
    }
    @synchronized(self) {
        NSNumber *key = @(index);
        MineMTLIndirectRenderCommand *command = [commands objectForKey:key];
        if (!command) {
            command = [[[MineMTLIndirectRenderCommand alloc] initWithDevice:_device descriptor:descriptor] autorelease];
            [commands setObject:command forKey:key];
        }
        return command;
    }
}
- (id<MTLIndirectComputeCommand>)indirectComputeCommandAtIndex:(NSUInteger)index {
    if (!computeIndexes || index >= _size) {
        metalRaise(@"Metal indirect compute command requires a compute buffer and a valid index");
        return nil;
    }
    @synchronized(self) {
        NSNumber *key = @(index);
        MineMTLIndirectComputeCommand *command = [commands objectForKey:key];
        if (!command) {
            command = [[[MineMTLIndirectComputeCommand alloc] initWithDevice:_device descriptor:descriptor] autorelease];
            command->slot=(uint32_t)index;
            [commands setObject:command forKey:key];
            [computeIndexes addIndex:index];
        }
        return command;
    }
}
- (void)resetWithRange:(NSRange)range {
    if (range.location > _size || range.length > _size - range.location) {
        metalRaise(@"Metal indirect command reset range is out of bounds");
        return;
    }
    @synchronized(self) {
        for (NSNumber *index in commands)
            if (NSLocationInRange(index.unsignedIntegerValue, range)) [[commands objectForKey:index] reset];
    }
}
- (void)dealloc {
    [_label release];
    [_device release];
    [commands release];
    [computeIndexes release];
    [descriptor release];
    [super dealloc];
}
@end
