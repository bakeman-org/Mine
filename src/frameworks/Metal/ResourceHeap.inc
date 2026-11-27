/* SPDX-License-Identifier: MIT */
static BOOL heapTextureRequest(MTLTextureDescriptor *descriptor, uint32_t operation,
                               mine_metal_heap_request *request) {
    if (![descriptor isKindOfClass:MTLTextureDescriptor.class] ||
        !mineMetalDecodeOptions(descriptor.resourceOptions,NULL,NULL,NULL) ||
        !descriptor.width || !descriptor.height || descriptor.width>UINT32_MAX ||
        descriptor.height>UINT32_MAX || descriptor.pixelFormat>UINT32_MAX ||
        descriptor.depth!=1 || !descriptor.arrayLength || descriptor.arrayLength>UINT32_MAX ||
        !descriptor.mipmapLevelCount || descriptor.mipmapLevelCount>32 ||
        !descriptor.sampleCount || descriptor.sampleCount>UINT32_MAX ||
        (descriptor.usage & ~(MTLTextureUsageRenderTarget|MTLTextureUsageShaderRead|MTLTextureUsageShaderWrite))) return NO;
    uint32_t shape = MINE_METAL_VIEW_2D;
    uint32_t layers = (uint32_t)descriptor.arrayLength;
    switch (descriptor.textureType) {
    case MTLTextureType2D:
        if(layers!=1 || descriptor.sampleCount!=1)return NO;
        break;
    case MTLTextureType2DMultisample:
        if(layers!=1 || descriptor.sampleCount<=1 || descriptor.storageMode!=MTLStorageModePrivate ||
           descriptor.mipmapLevelCount!=1 || descriptor.usage!=MTLTextureUsageRenderTarget) return NO;
        break;
    case MTLTextureType2DArray:
        if(descriptor.sampleCount!=1)return NO;
        shape = MINE_METAL_VIEW_2D_ARRAY;
        break;
    case MTLTextureTypeCube:
        if(layers!=1 || descriptor.sampleCount!=1 || descriptor.width!=descriptor.height)return NO;
        shape = MINE_METAL_VIEW_CUBE;
        layers = 6;
        break;
    default:
        return NO;
    }
    const BOOL depth = descriptor.pixelFormat==MTLPixelFormatDepth32Float ||
        descriptor.pixelFormat==MTLPixelFormatDepth24Unorm_Stencil8 ||
        descriptor.pixelFormat==MTLPixelFormatDepth32Float_Stencil8;
    if(depth && (shape!=MINE_METAL_VIEW_2D || descriptor.storageMode!=MTLStorageModePrivate ||
        descriptor.mipmapLevelCount!=1 || descriptor.usage!=MTLTextureUsageRenderTarget)) return NO;
    *request = (mine_metal_heap_request){.operation=operation,
        .texture={(uint32_t)descriptor.width,(uint32_t)descriptor.height,(uint32_t)descriptor.pixelFormat,
                  (uint32_t)descriptor.mipmapLevelCount,layers,shape,
                  (descriptor.usage&MTLTextureUsageRenderTarget?MINE_METAL_TEXTURE_RENDER_TARGET:0) |
                  (descriptor.usage&MTLTextureUsageShaderWrite?MINE_METAL_TEXTURE_SHADER_WRITE:0)},
        .samples=(uint32_t)descriptor.sampleCount};
    return YES;
}

@interface MineMTLHeap : NSObject <MTLHeap> {
    mine_metal_handle _handle;
    id<MTLDevice> _device;
    NSString *_label;
    NSUInteger _size, _storageMode, _cpuCacheMode, _hazardTrackingMode, _type;
}
- (instancetype)initWithHandle:(mine_metal_handle)handle device:(id<MTLDevice>)device
                     descriptor:(MTLHeapDescriptor *)descriptor;
@end

@implementation MineMTLHeap
@synthesize device=_device, label=_label, size=_size, storageMode=_storageMode, cpuCacheMode=_cpuCacheMode,
            hazardTrackingMode=_hazardTrackingMode, type=_type;
- (instancetype)initWithHandle:(mine_metal_handle)handle device:(id<MTLDevice>)device
                     descriptor:(MTLHeapDescriptor *)descriptor {
    if ((self=[super init])) {
        _handle=handle;
        _device=[device retain];
        _size=descriptor.size;
        _storageMode=descriptor.storageMode;
        _cpuCacheMode=descriptor.cpuCacheMode;
        _hazardTrackingMode=mineMetalResolvedHazard(descriptor.hazardTrackingMode,YES);
        _type=descriptor.type;
    }
    return self;
}
- (mine_metal_heap_result)mineStatsForAlignment:(NSUInteger)alignment {
    mine_metal_heap_request request={.operation=MINE_METAL_HEAP_STATS,.length=alignment};
    mine_metal_heap_result result={0};
    mine_host_metal_heap_operation(_handle,&request,&result,NULL,0);
    return result;
}
- (NSUInteger)usedSize { return [self mineStatsForAlignment:1].used; }
- (NSUInteger)currentAllocatedSize { return [self mineStatsForAlignment:1].allocated; }
- (NSUInteger)maxAvailableSizeWithAlignment:(NSUInteger)alignment {
    return [self mineStatsForAlignment:alignment].available;
}
- (MTLResourceOptions)resourceOptions { return mineMetalOptions(_storageMode,_cpuCacheMode,_hazardTrackingMode); }

- (MTLBuffer *)mineNewBufferWithLength:(NSUInteger)length options:(MTLResourceOptions)options
                                offset:(uint64_t)offset {
    NSUInteger storage=0,cache=0;
    if (!length || !mineMetalDecodeOptions(options,&storage,&cache,NULL) ||
        storage!=_storageMode || cache!=_cpuCacheMode) return nil;
    mine_metal_heap_request request={.operation=MINE_METAL_HEAP_NEW_BUFFER,
        .flags=(_storageMode==MTLStorageModePrivate?MINE_METAL_HEAP_PRIVATE:0),.length=length,.offset=offset};
    mine_metal_heap_result result={0};
    if(mine_host_metal_heap_operation(_handle,&request,&result,NULL,0))return nil;
    MTLBuffer *buffer=[[MTLBuffer alloc] initWithHandle:result.handle device:_device length:length options:self.resourceOptions];
    if(!buffer){releaseHandle(result.handle);return nil;}
    buffer->_heap=[self retain];
    buffer->_heapOffset=result.offset;
    return buffer;
}
- (MTLBuffer *)newBufferWithLength:(NSUInteger)length options:(NSUInteger)options {
    if(_type!=MTLHeapTypeAutomatic)return nil;
    return [self mineNewBufferWithLength:length options:options offset:UINT64_MAX];
}
- (MTLBuffer *)newBufferWithLength:(NSUInteger)length options:(NSUInteger)options offset:(NSUInteger)offset {
    if(_type!=MTLHeapTypePlacement || offset==UINT64_MAX)return nil;
    return [self mineNewBufferWithLength:length options:options offset:offset];
}
- (MTLTexture *)mineNewTextureWithDescriptor:(MTLTextureDescriptor *)descriptor offset:(uint64_t)offset {
    mine_metal_heap_request request;
    if(!heapTextureRequest(descriptor,MINE_METAL_HEAP_NEW_TEXTURE,&request) ||
       descriptor.storageMode!=_storageMode || descriptor.cpuCacheMode!=_cpuCacheMode)return nil;
    request.offset=offset;
    mine_metal_heap_result result={0};
    if(mine_host_metal_heap_operation(_handle,&request,&result,NULL,0))return nil;
    MTLTexture *texture=[[MTLTexture alloc] initWithHandle:result.handle device:_device surface:NULL descriptor:descriptor];
    if(!texture){releaseHandle(result.handle);return nil;}
    texture->_heap=[self retain];
    texture->_heapOffset=result.offset;
    texture->_resourceOptions=self.resourceOptions;
    return texture;
}
- (MTLTexture *)newTextureWithDescriptor:(MTLTextureDescriptor *)descriptor {
    if(_type!=MTLHeapTypeAutomatic)return nil;
    return [self mineNewTextureWithDescriptor:descriptor offset:UINT64_MAX];
}
- (MTLTexture *)newTextureWithDescriptor:(MTLTextureDescriptor *)descriptor offset:(NSUInteger)offset {
    if(_type!=MTLHeapTypePlacement || offset==UINT64_MAX)return nil;
    return [self mineNewTextureWithDescriptor:descriptor offset:offset];
}
- (void)dealloc { releaseHandle(_handle); [_device release]; [_label release]; [super dealloc]; }
@end

@implementation MineMTLDevice (MineResourceHeap)
- (id<MTLHeap>)newHeapWithDescriptor:(MTLHeapDescriptor *)descriptor {
    if (![descriptor isKindOfClass:MTLHeapDescriptor.class] || !descriptor.size ||
        (descriptor.storageMode!=MTLStorageModeShared && descriptor.storageMode!=MTLStorageModePrivate) ||
        descriptor.cpuCacheMode>MTLCPUCacheModeWriteCombined ||
        descriptor.hazardTrackingMode>MTLHazardTrackingModeTracked ||
        (descriptor.type!=MTLHeapTypeAutomatic && descriptor.type!=MTLHeapTypePlacement) ||
        !mineMetalDecodeOptions(descriptor.resourceOptions,NULL,NULL,NULL))return nil;
    const uint32_t flags=(descriptor.storageMode==MTLStorageModePrivate?MINE_METAL_HEAP_PRIVATE:0) |
        (descriptor.cpuCacheMode==MTLCPUCacheModeWriteCombined?MINE_METAL_HEAP_WRITE_COMBINED:0) |
        (descriptor.type==MTLHeapTypePlacement?MINE_METAL_HEAP_PLACEMENT:0);
    mine_metal_heap_request request={.operation=MINE_METAL_HEAP_CREATE,.flags=flags,.length=descriptor.size};
    mine_metal_heap_result result={0};
    if(mine_host_metal_heap_operation(_handle,&request,&result,NULL,0))return nil;
    MineMTLHeap *heap=[[MineMTLHeap alloc] initWithHandle:result.handle device:self descriptor:descriptor];
    if(!heap)releaseHandle(result.handle);
    return heap;
}
- (MTLSizeAndAlign)heapBufferSizeAndAlignWithLength:(NSUInteger)length options:(NSUInteger)options {
    NSUInteger storage=0;
    if(!length || !mineMetalDecodeOptions(options,&storage,NULL,NULL) ||
       (storage!=MTLStorageModePrivate && storage!=MTLStorageModeShared))return (MTLSizeAndAlign){0};
    mine_metal_heap_request request={.operation=MINE_METAL_HEAP_BUFFER_SIZE,.length=length,
        .flags=(storage==MTLStorageModePrivate?MINE_METAL_HEAP_PRIVATE:0)};
    mine_metal_heap_result result={0};
    mine_host_metal_heap_operation(_handle,&request,&result,NULL,0);
    return (MTLSizeAndAlign){result.size,result.alignment};
}
- (MTLSizeAndAlign)heapTextureSizeAndAlignWithDescriptor:(MTLTextureDescriptor *)descriptor {
    mine_metal_heap_request request;
    if(!heapTextureRequest(descriptor,MINE_METAL_HEAP_TEXTURE_SIZE,&request) ||
       (descriptor.storageMode!=MTLStorageModeShared && descriptor.storageMode!=MTLStorageModePrivate))
        return (MTLSizeAndAlign){0};
    mine_metal_heap_result result={0};
    mine_host_metal_heap_operation(_handle,&request,&result,NULL,0);
    return (MTLSizeAndAlign){result.size,result.alignment};
}
@end
