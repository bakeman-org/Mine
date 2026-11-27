/* SPDX-License-Identifier: MIT */
#import <Metal/Metal.h>

@implementation MTLVertexAttributeDescriptor
@synthesize format=_format, offset=_offset, bufferIndex=_bufferIndex;
@end

@implementation MTLVertexBufferLayoutDescriptor
@synthesize stepFunction=_stepFunction, stepRate=_stepRate, stride=_stride;
- (instancetype)init {
    if ((self=[super init])) {
        _stepFunction=MTLVertexStepFunctionPerVertex;
        _stepRate=1;
    }
    return self;
}
@end

@implementation MTLVertexDescriptor {
    NSMutableArray<MTLVertexAttributeDescriptor *> *_attributes;
    NSMutableArray<MTLVertexBufferLayoutDescriptor *> *_layouts;
}
+ (instancetype)vertexDescriptor { return [[[self alloc] init] autorelease]; }
- (instancetype)init {
    if ((self=[super init])) {
        _attributes=[[NSMutableArray alloc] initWithCapacity:31];
        _layouts=[[NSMutableArray alloc] initWithCapacity:31];
        for (NSUInteger index=0; index<31; ++index) {
            MTLVertexAttributeDescriptor *attribute=[MTLVertexAttributeDescriptor new];
            MTLVertexBufferLayoutDescriptor *layout=[MTLVertexBufferLayoutDescriptor new];
            [_attributes addObject:attribute];
            [_layouts addObject:layout];
            [attribute release];
            [layout release];
        }
    }
    return self;
}
- (NSArray *)attributes { return _attributes; }
- (NSArray *)layouts { return _layouts; }
- (id)copyWithZone:(NSZone *)zone {
    MTLVertexDescriptor *copy=[[[self class] allocWithZone:zone] init];
    for (NSUInteger index=0; index<_attributes.count; ++index) {
        MTLVertexAttributeDescriptor *source=_attributes[index];
        MTLVertexAttributeDescriptor *destination=copy->_attributes[index];
        destination.format=source.format;
        destination.offset=source.offset;
        destination.bufferIndex=source.bufferIndex;
        MTLVertexBufferLayoutDescriptor *layout=_layouts[index];
        MTLVertexBufferLayoutDescriptor *target=copy->_layouts[index];
        target.stepFunction=layout.stepFunction;
        target.stepRate=layout.stepRate;
        target.stride=layout.stride;
    }
    return copy;
}
- (void)dealloc {
    [_attributes release];
    [_layouts release];
    [super dealloc];
}
@end
