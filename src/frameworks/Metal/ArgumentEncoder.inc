/* SPDX-License-Identifier: MIT */
#include <mine/metal_argument_buffer.h>

@interface MTLBuffer (MineArgumentResources)
- (void)mineSetArgumentResource:(id)resource atOffset:(NSUInteger)position kind:(uint32_t)kind bufferOffset:(NSUInteger)offset;
- (id)mineArgumentResourceAtOffset:(NSUInteger)position kind:(uint32_t)kind bufferOffset:(NSUInteger *)offset;
@end

@implementation MTLBuffer (MineArgumentResources)
- (void)mineSetArgumentResource:(id)resource atOffset:(NSUInteger)position kind:(uint32_t)kind bufferOffset:(NSUInteger)offset {
    // Vulkan consumes separate resource descriptors. Keep guest objects and
    // offsets here instead of storing host handles or pointers in guest bytes.
    @synchronized(self) {
        NSNumber *key=@(position);
        if (!resource) {
            [_argumentResources removeObjectForKey:key];
            return;
        }
        if (!_argumentResources) _argumentResources=[NSMutableDictionary new];
        id target=resource==self ? (id)[NSNull null] : resource;
        NSArray *existing=[_argumentResources objectForKey:key];
        if (existing && [existing objectAtIndex:1]==target && [[existing objectAtIndex:0] unsignedIntValue]==kind &&
            [[existing objectAtIndex:2] unsignedIntegerValue]==offset) return;
        [_argumentResources setObject:@[@(kind),target,@(offset)] forKey:key];
    }
}
- (id)mineArgumentResourceAtOffset:(NSUInteger)position kind:(uint32_t)kind bufferOffset:(NSUInteger *)offset {
    @synchronized(self) {
        if (offset) *offset=0;
        NSArray *entry=[_argumentResources objectForKey:@(position)];
        if (!entry || [[entry objectAtIndex:0] unsignedIntValue]!=kind) return nil;
        if (offset) *offset=[[entry objectAtIndex:2] unsignedIntegerValue];
        id resource=[entry objectAtIndex:1];
        return [[(resource==[NSNull null] ? self : resource) retain] autorelease];
    }
}
@end

@interface MineMTLArgumentEncoder : NSObject <MTLArgumentEncoder> {
    id<MTLDevice> _device;
    MTLBuffer *_destination;
    NSUInteger _base;
    mine_air_argument_buffer_info _layout;
    NSData *_members;
}
- (instancetype)initWithDevice:(id<MTLDevice>)device layout:(mine_air_argument_buffer_info)layout members:(NSData *)members;
@end

static BOOL argumentMemberLayout(NSUInteger type,uint32_t *kind,uint32_t *size,uint32_t *alignment) {
    if (type==MTLDataTypeTexture || type==MTLDataTypeSampler || type==MTLDataTypePointer) {
        *kind=type==MTLDataTypeTexture ? MINE_AIR_ARGUMENT_TEXTURE :
              type==MTLDataTypeSampler ? MINE_AIR_ARGUMENT_SAMPLER : MINE_AIR_ARGUMENT_BUFFER;
        *size=*alignment=8;
        return YES;
    }
    *kind=MINE_AIR_ARGUMENT_INLINE;
    uint32_t width,lanes,columns=1;
    if ((type>=MTLDataTypeFloat2x2 && type<=MTLDataTypeFloat4x4) ||
        (type>=MTLDataTypeHalf2x2 && type<=MTLDataTypeHalf4x4)) {
        BOOL half=type>=MTLDataTypeHalf2x2;
        uint32_t index=type-(half ? MTLDataTypeHalf2x2 : MTLDataTypeFloat2x2);
        width=half ? 2 : 4;
        columns=2+index/3;
        lanes=2+index%3;
    } else {
        struct { NSUInteger first; uint32_t width; } vectors[]={
            {MTLDataTypeFloat,4},{MTLDataTypeHalf,2},{MTLDataTypeInt,4},{MTLDataTypeUInt,4},
            {MTLDataTypeShort,2},{MTLDataTypeUShort,2},{MTLDataTypeChar,1},{MTLDataTypeUChar,1},
            {MTLDataTypeBool,1},{MTLDataTypeLong,8},{MTLDataTypeULong,8}
        };
        width=lanes=0;
        for (NSUInteger i=0;i<sizeof(vectors)/sizeof(vectors[0]);i++) {
            if (type>=vectors[i].first && type-vectors[i].first<4) {
                width=vectors[i].width;
                lanes=1+(uint32_t)(type-vectors[i].first);
                break;
            }
        }
        if (!width) return NO;
    }
    *alignment=width*(lanes==3 ? 4 : lanes);
    *size=*alignment*columns;
    return YES;
}

@implementation MineMTLDevice (MineArgumentEncoders)
- (id<MTLArgumentEncoder>)newArgumentEncoderWithArguments:(NSArray<MTLArgumentDescriptor *> *)arguments {
    if (![arguments isKindOfClass:NSArray.class] || !arguments.count ||
        arguments.count>SIZE_MAX/sizeof(mine_air_argument_buffer_member)) return nil;
    for (id argument in arguments) if (![argument isKindOfClass:MTLArgumentDescriptor.class]) return nil;
    NSArray *ordered=[arguments sortedArrayUsingComparator:^NSComparisonResult(MTLArgumentDescriptor *a,MTLArgumentDescriptor *b){
        return a.index<b.index ? NSOrderedAscending : a.index>b.index ? NSOrderedDescending : NSOrderedSame;
    }];
    NSMutableData *records=[NSMutableData dataWithLength:ordered.count*sizeof(mine_air_argument_buffer_member)];
    mine_air_argument_buffer_member *out=records.mutableBytes;
    uint64_t length=0,nextID=0;
    uint32_t maxAlignment=1;
    for (MTLArgumentDescriptor *argument in ordered) {
        uint32_t kind,size,align;
        if (!argumentMemberLayout(argument.dataType,&kind,&size,&align)) return nil;
        NSUInteger count=argument.arrayLength ?: 1;
        if (argument.index<nextID || argument.index>UINT32_MAX || count>UINT32_MAX ||
            count-1>UINT32_MAX-argument.index || argument.access>MTLArgumentAccessWriteOnly) return nil;
        if (argument.constantBlockAlignment) {
            NSUInteger explicitAlignment=argument.constantBlockAlignment;
            if (kind!=MINE_AIR_ARGUMENT_INLINE || explicitAlignment>UINT32_MAX ||
                (explicitAlignment&(explicitAlignment-1))) return nil;
            if (explicitAlignment>align) align=(uint32_t)explicitAlignment;
        }
        if (align>maxAlignment) maxAlignment=align;
        length=(length+align-1)&~((uint64_t)align-1);
        if (length>UINT32_MAX || count>(UINT32_MAX-length)/size) return nil;
        *out++=(mine_air_argument_buffer_member){(uint32_t)argument.index,kind,(uint32_t)length,(uint32_t)count,size,
            (uint32_t)argument.dataType,(uint32_t)argument.access,0};
        length+=count*size;
        nextID=argument.index+count;
    }
    length=(length+maxAlignment-1)&~((uint64_t)maxAlignment-1);
    if (length>UINT32_MAX) return nil;
    mine_air_argument_buffer_info layout={(uint32_t)length,maxAlignment};
    return [[MineMTLArgumentEncoder alloc] initWithDevice:self layout:layout members:records];
}
@end

@implementation MineMTLFunction (MineArgumentEncoders)
- (id<MTLArgumentEncoder>)newArgumentEncoderWithBufferIndex:(NSUInteger)index {
    if (index>UINT32_MAX) return nil;
    mine_air_argument_buffer_info layout={0};
    char message[512]={0};
    size_t count=0;
    int status=mine_host_metal_argument_buffer_layout(_handle,(uint32_t)index,&layout,NULL,0,&count,message,sizeof(message));
    if (status || !count || count>SIZE_MAX/sizeof(mine_air_argument_buffer_member)) return nil;
    NSMutableData *records=[NSMutableData dataWithLength:count*sizeof(mine_air_argument_buffer_member)];
    status=mine_host_metal_argument_buffer_layout(_handle,(uint32_t)index,&layout,records.mutableBytes,count,&count,message,sizeof(message));
    if (status) return nil;
    return [[MineMTLArgumentEncoder alloc] initWithDevice:_device layout:layout members:records];
}
@end

static int compareArgumentIDs(const void *left,const void *right) {
    uint32_t a=((const mine_air_argument_buffer_member *)left)->index;
    uint32_t b=((const mine_air_argument_buffer_member *)right)->index;
    return (a>b)-(a<b);
}

@implementation MineMTLArgumentEncoder
@synthesize device=_device,label=_label;
- (instancetype)initWithDevice:(id<MTLDevice>)device layout:(mine_air_argument_buffer_info)layout members:(NSData *)members {
    if ((self=[super init])) {
        if (!layout.encoded_length || !layout.alignment || (layout.alignment&(layout.alignment-1)) ||
            layout.encoded_length%layout.alignment || members.length%sizeof(mine_air_argument_buffer_member)) {
            [self release]; return nil;
        }
        NSMutableData *ordered=[members mutableCopy];
        _members=ordered;
        mine_air_argument_buffer_member *fields=ordered.mutableBytes;
        NSUInteger count=ordered.length/sizeof(*fields);
        qsort(fields,count,sizeof(*fields),compareArgumentIDs);
        uint64_t nextID=0;
        for (NSUInteger i=0;i<count;i++) {
            const mine_air_argument_buffer_member *m=fields+i;
            if (m->index<nextID || !m->array_length || m->array_length-1>UINT32_MAX-m->index ||
                !m->stride || m->offset>layout.encoded_length || m->array_length>(layout.encoded_length-m->offset)/m->stride) {
                [self release]; return nil;
            }
            nextID=(uint64_t)m->index+m->array_length;
        }
        _device=[device retain];
        _layout=layout;
    }
    return self;
}
- (NSUInteger)encodedLength { return _layout.encoded_length; }
- (NSUInteger)alignment { return _layout.alignment; }
- (void)setArgumentBuffer:(MTLBuffer *)buffer offset:(NSUInteger)offset {
    [self setArgumentBuffer:buffer startOffset:offset arrayElement:0];
}
- (void)setArgumentBuffer:(MTLBuffer *)buffer startOffset:(NSUInteger)offset arrayElement:(NSUInteger)element {
    if (buffer && (![buffer isKindOfClass:MTLBuffer.class] || buffer.device!=_device ||
        buffer.storageMode==MTLStorageModePrivate || buffer.storageMode==MTLStorageModeMemoryless ||
        offset>buffer.length || offset%_layout.alignment || element>=(buffer.length-offset)/_layout.encoded_length)) {
        metalRaise(@"Invalid Metal argument buffer, offset or array element"); return;
    }
    [buffer retain]; [_destination release]; _destination=buffer;
    _base=buffer ? offset+element*_layout.encoded_length : 0;
}
- (NSUInteger)positionAtIndex:(NSUInteger)index kind:(uint32_t)kind {
    const mine_air_argument_buffer_member *fields=_members.bytes;
    NSUInteger low=0,high=_members.length/sizeof(*fields);
    while (low<high) {
        NSUInteger mid=low+(high-low)/2;
        const mine_air_argument_buffer_member *m=fields+mid;
        if (index<m->index) high=mid;
        else if (index-m->index>=m->array_length) low=mid+1;
        else if (m->kind==kind) return _base+m->offset+(index-m->index)*m->stride;
        else break;
    }
    metalRaise(@"Argument ID or resource type does not match the Metal argument encoder");
    return 0;
}
- (void)setResources:(id const *)resources offsets:(const NSUInteger *)offsets range:(NSRange)range kind:(uint32_t)kind {
    if (!range.length) return;
    if (!_destination || !resources || (kind==MINE_AIR_ARGUMENT_BUFFER && !offsets) ||
        range.location>UINT32_MAX || range.length-1>UINT32_MAX-range.location) {
        metalRaise(@"A destination buffer and a valid range of Metal arguments are required"); return;
    }
    Class expected=kind==MINE_AIR_ARGUMENT_BUFFER ? MTLBuffer.class :
                   kind==MINE_AIR_ARGUMENT_TEXTURE ? MTLTexture.class : MineMTLRenderSampler.class;
    // Validate the entire batch before changing any previous bindings.
    for (NSUInteger i=0;i<range.length;i++) {
        [self positionAtIndex:range.location+i kind:kind];
        id value=resources[i];
        if (value && (![value isKindOfClass:expected] || [value device]!=_device ||
            (kind==MINE_AIR_ARGUMENT_BUFFER && offsets[i]>=[(MTLBuffer *)value length]) ||
            (kind==MINE_AIR_ARGUMENT_SAMPLER && !((MineMTLRenderSampler *)value)->supportsArgumentBuffers))) {
            metalRaise(@"Argument resource or buffer offset is invalid for this Metal device"); return;
        }
    }
    for (NSUInteger i=0;i<range.length;i++) {
        NSUInteger position=[self positionAtIndex:range.location+i kind:kind];
        [_destination mineSetArgumentResource:resources[i] atOffset:position kind:kind bufferOffset:offsets ? offsets[i] : 0];
    }
}
- (void)setBuffer:(MTLBuffer *)buffer offset:(NSUInteger)offset atIndex:(NSUInteger)index {
    [self setBuffers:&buffer offsets:&offset withRange:NSMakeRange(index,1)];
}
- (void)setBuffers:(MTLBuffer *const *)buffers offsets:(const NSUInteger *)offsets withRange:(NSRange)range {
    [self setResources:(id const *)buffers offsets:offsets range:range kind:MINE_AIR_ARGUMENT_BUFFER];
}
- (void)setTexture:(MTLTexture *)texture atIndex:(NSUInteger)index {
    [self setTextures:&texture withRange:NSMakeRange(index,1)];
}
- (void)setTextures:(MTLTexture *const *)textures withRange:(NSRange)range {
    [self setResources:(id const *)textures offsets:NULL range:range kind:MINE_AIR_ARGUMENT_TEXTURE];
}
- (void)setSamplerState:(id<MTLSamplerState>)sampler atIndex:(NSUInteger)index {
    [self setSamplerStates:&sampler withRange:NSMakeRange(index,1)];
}
- (void)setSamplerStates:(id<MTLSamplerState> const *)samplers withRange:(NSRange)range {
    [self setResources:(id const *)samplers offsets:NULL range:range kind:MINE_AIR_ARGUMENT_SAMPLER];
}
- (void *)constantDataAtIndex:(NSUInteger)index {
    if (!_destination) { metalRaise(@"Select a destination Metal argument buffer before encoding constants"); return NULL; }
    NSUInteger position=[self positionAtIndex:index kind:MINE_AIR_ARGUMENT_INLINE];
    void *bytes=_destination.contents;
    if (!bytes) { metalRaise(@"The argument buffer has no CPU-accessible storage"); return NULL; }
    return (uint8_t *)bytes+position;
}
- (void)dealloc { [_destination release]; [_members release]; [_device release]; [_label release]; [super dealloc]; }
@end
