/* SPDX-License-Identifier: MIT */
#import <AVFoundation/AVFoundation.h>
#import <Metal/Metal.h>
#import <VideoToolbox/VideoToolbox.h>
#include <mine/pixel_abi.h>
#include <mine/ycbcr_abi.h>
#if defined(__arm64__)
#include <fenv.h>
#endif
#include <limits.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

AVLayerVideoGravity const AVLayerVideoGravityResize=@"AVLayerVideoGravityResize";
AVLayerVideoGravity const AVLayerVideoGravityResizeAspect=@"AVLayerVideoGravityResizeAspect";
AVLayerVideoGravity const AVLayerVideoGravityResizeAspectFill=@"AVLayerVideoGravityResizeAspectFill";
NSNotificationName const AVSampleBufferDisplayLayerFailedToDecodeNotification=@"AVSampleBufferDisplayLayerFailedToDecodeNotification";
NSNotificationName const AVSampleBufferDisplayLayerReadyForDisplayDidChangeNotification=@"AVSampleBufferDisplayLayerReadyForDisplayDidChangeNotification";
NSString *const AVSampleBufferDisplayLayerFailedToDecodeNotificationErrorKey=@"AVSampleBufferDisplayLayerFailedToDecodeNotificationErrorKey";

static const NSUInteger queueCapacity=12;
static BOOL validTime(CMTime time) {
    return CMTIME_IS_VALID(time) && !(time.flags&kCMTimeFlags_ImpliedValueFlagsMask) && time.timescale>0;
}

static CGRect fittedFrame(CGRect bounds,CGSize source,AVLayerVideoGravity gravity) {
    if (source.width<=0 || source.height<=0 || [gravity isEqual:AVLayerVideoGravityResize])return bounds;
    CGFloat x=bounds.size.width/source.width,y=bounds.size.height/source.height;
    CGFloat scale=[gravity isEqual:AVLayerVideoGravityResizeAspectFill] ? fmax(x,y) : fmin(x,y);
    CGFloat width=source.width*scale,height=source.height*scale;
    return CGRectMake(bounds.origin.x+(bounds.size.width-width)/2,bounds.origin.y+(bounds.size.height-height)/2,width,height);
}

static void releasePixelProvider(void *context,const void *bytes,size_t size) {
    (void)bytes;(void)size;
    CVPixelBufferRef pixel=context;
    CVPixelBufferUnlockBaseAddress(pixel,kCVPixelBufferLock_ReadOnly);
    CVPixelBufferRelease(pixel);
}

static CGImageRef packedImage(CVPixelBufferRef pixel) {
    if (CVPixelBufferLockBaseAddress(pixel,kCVPixelBufferLock_ReadOnly))return NULL;
    void *base=CVPixelBufferGetBaseAddress(pixel);
    size_t width=CVPixelBufferGetWidth(pixel),height=CVPixelBufferGetHeight(pixel),row=CVPixelBufferGetBytesPerRow(pixel);
    if (!base || !width || !height || row<width*4 || row>SIZE_MAX/height) {
        CVPixelBufferUnlockBaseAddress(pixel,kCVPixelBufferLock_ReadOnly);
        return NULL;
    }
    CGDataProviderRef provider=CGDataProviderCreateWithData(CVPixelBufferRetain(pixel),base,row*height,releasePixelProvider);
    if (!provider) { releasePixelProvider(pixel,base,row*height);return NULL; }
    CGColorSpaceRef color=CGColorSpaceCreateDeviceRGB();
    CGImageRef image=CGImageCreate(width,height,8,32,row,color,kCGBitmapByteOrder32Little|kCGImageAlphaPremultipliedFirst,
        provider,NULL,true,kCGRenderingIntentDefault);
    CGColorSpaceRelease(color);
    CGDataProviderRelease(provider);
    return image;
}

typedef mine_ycbcr_matrix Conversion;
static Conversion videoConversion(CVPixelBufferRef pixel) {
    OSType format=CVPixelBufferGetPixelFormatType(pixel);
    BOOL full=format==kCVPixelFormatType_420YpCbCr8BiPlanarFullRange;
    if (format==kCVPixelFormatType_422YpCbCr8) {
        CFTypeRef range=CVBufferCopyAttachment(pixel,kCMFormatDescriptionExtension_FullRangeVideo,NULL);
        full=range && CFGetTypeID(range)==CFBooleanGetTypeID() && CFBooleanGetValue((CFBooleanRef)range);
        CFRelease(range);
    }
    id matrix=[(id)CVBufferCopyAttachment(pixel,kCVImageBufferYCbCrMatrixKey,NULL) autorelease];
    double kr=.299,kb=.114;
    if ([matrix isEqual:(id)kCVImageBufferYCbCrMatrix_ITU_R_2020]) { kr=.2627;kb=.0593; }
    else if ([matrix isEqual:(id)kCVImageBufferYCbCrMatrix_ITU_R_709_2] || (!matrix && CVPixelBufferGetHeight(pixel)>=720)) {
        kr=.2126;kb=.0722;
    }
    double kg=1-kr-kb;
    return (Conversion){
        {full ? 0 : 16.0f/255,full ? 1 : 255.0f/219,128.0f/255,full ? 1 : 255.0f/224},
        {1,0,(float)(2*(1-kr)),0},
        {1,(float)(-2*kb*(1-kb)/kg),(float)(-2*kr*(1-kr)/kg),0},
        {1,(float)(2*(1-kb)),0,0}
    };
}

static uint8_t convertedChannel(const float *matrix,float y,float cb,float cr) {
    // Explicit builtins keep these operations in the pixel loop even with -fno-builtin.
    float value=matrix[0]*y+matrix[1]*cb+matrix[2]*cr;
    float clamped=255*__builtin_fminf(1,__builtin_fmaxf(0,value));
#if defined(__arm64__)
    // ARM guest lrintf delegates to host libm, which uses nearest-even independently of guest FPCR.
    return (uint8_t)__builtin_roundevenf(clamped);
#else
    return (uint8_t)__builtin_lrintf(clamped);
#endif
}
static void writeConvertedPixel(uint8_t *pixel,const Conversion *transform,uint8_t y,float cb,float cr) {
    float luminance=(y/255.0f-transform->scale[0])*transform->scale[1];
    pixel[0]=convertedChannel(transform->blue,luminance,cb,cr);
    pixel[1]=convertedChannel(transform->green,luminance,cb,cr);
    pixel[2]=convertedChannel(transform->red,luminance,cb,cr);
    pixel[3]=255;
}
static void releaseConvertedImage(void *context,const void *bytes,size_t size) { (void)context;(void)size;free((void *)bytes); }
static CGImageRef convertedImage(uint8_t *bytes,size_t width,size_t height) {
    if (!bytes)return NULL;
    CGDataProviderRef provider=CGDataProviderCreateWithData(NULL,bytes,width*height*4,releaseConvertedImage);
    if (!provider) { free(bytes);return NULL; }
    CGColorSpaceRef color=CGColorSpaceCreateDeviceRGB();
    CGImageRef image=CGImageCreate(width,height,8,32,width*4,color,kCGBitmapByteOrder32Little|kCGImageAlphaPremultipliedFirst,
        provider,NULL,true,kCGRenderingIntentDefault);
    CGColorSpaceRelease(color);CGDataProviderRelease(provider);
    return image;
}
#if defined(__arm64__)
static BOOL convertOnHost(Conversion matrix,uint32_t format,size_t width,size_t height,
                          const uint8_t *y,size_t yStride,const uint8_t *cb,size_t cbStride,
                          const uint8_t *cr,size_t crStride,uint8_t *destination) {
    if (fegetround()!=FE_TONEAREST || width>UINT32_MAX || height>UINT32_MAX ||
        yStride>UINT32_MAX || cbStride>UINT32_MAX || crStride>UINT32_MAX)return NO;
    mine_ycbcr_frame frame={matrix,format,(uint32_t)width,(uint32_t)height,
        {(uint32_t)yStride,(uint32_t)cbStride,(uint32_t)crStride}};
    return mine_host_ycbcr_to_bgra(&frame,y,cb,cr,destination)!=0;
}
#endif
static CGImageRef packed422Image(CVPixelBufferRef pixel) {
    size_t width=CVPixelBufferGetWidth(pixel),height=CVPixelBufferGetHeight(pixel);
    if (!width || !height || width>SIZE_MAX/4/height || CVPixelBufferLockBaseAddress(pixel,kCVPixelBufferLock_ReadOnly))return NULL;
    const uint8_t *base=CVPixelBufferGetBaseAddress(pixel);
    size_t stride=CVPixelBufferGetBytesPerRow(pixel),pairs=width/2+width%2;
    uint8_t *bytes=base && stride>=pairs*4 && stride<=SIZE_MAX/height ? malloc(width*height*4) : NULL;
    if (bytes) {
        Conversion transform=videoConversion(pixel);
#if defined(__arm64__)
        if (!convertOnHost(transform,MINE_YCBCR_2VUY,width,height,base,stride,NULL,0,NULL,0,bytes))
#endif
        for (size_t row=0;row<height;++row) {
            const uint8_t *pair=base+row*stride;
            uint8_t *outputRow=bytes+row*width*4;
            for (size_t col=0;col<width;col+=2,pair+=4) {
                float cb=(pair[0]/255.0f-transform.scale[2])*transform.scale[3];
                float cr=(pair[2]/255.0f-transform.scale[2])*transform.scale[3];
                uint8_t *destination=outputRow+col*4;
                writeConvertedPixel(destination,&transform,pair[1],cb,cr);
                if (col+1<width)writeConvertedPixel(destination+4,&transform,pair[3],cb,cr);
            }
        }
    }
    CVPixelBufferUnlockBaseAddress(pixel,kCVPixelBufferLock_ReadOnly);
    return convertedImage(bytes,width,height);
}
static CGImageRef planarImage(CVPixelBufferRef pixel) {
    size_t width=CVPixelBufferGetWidth(pixel),height=CVPixelBufferGetHeight(pixel);
    if (!width || !height || width>SIZE_MAX/4/height || CVPixelBufferLockBaseAddress(pixel,kCVPixelBufferLock_ReadOnly))return NULL;
    const uint8_t *y=CVPixelBufferGetBaseAddressOfPlane(pixel,0),*chroma=CVPixelBufferGetBaseAddressOfPlane(pixel,1);
    size_t ys=CVPixelBufferGetBytesPerRowOfPlane(pixel,0),cs=CVPixelBufferGetBytesPerRowOfPlane(pixel,1);
    BOOL separate=CVPixelBufferGetPlaneCount(pixel)==3;
    const uint8_t *crPlane=separate ? CVPixelBufferGetBaseAddressOfPlane(pixel,2) : NULL;
    size_t rs=separate ? CVPixelBufferGetBytesPerRowOfPlane(pixel,2) : 0;
    size_t chromaWidth=width/2+width%2;
    BOOL planes=y && chroma && ys>=width &&
        (separate ? crPlane && cs>=chromaWidth && rs>=chromaWidth : cs>=chromaWidth*2);
    uint8_t *bytes=planes ? malloc(width*height*4) : NULL;
    if (bytes) {
        Conversion transform=videoConversion(pixel);
        size_t chromaStep=separate ? 1 : 2;
#if defined(__arm64__)
        if (!convertOnHost(transform,separate ? MINE_YCBCR_Y420 : MINE_YCBCR_NV12,width,height,
            y,ys,chroma,cs,crPlane,rs,bytes))
#endif
        for (size_t row=0;row<height;++row) {
            const uint8_t *luma=y+row*ys,*cbRow=chroma+(row/2)*cs;
            const uint8_t *crRow=separate ? crPlane+(row/2)*rs : cbRow+1;
            uint8_t *outputRow=bytes+row*width*4;
            for (size_t col=0;col<width;col+=2) {
                size_t at=(col/2)*chromaStep;
                float cb=(cbRow[at]/255.0f-transform.scale[2])*transform.scale[3];
                float cr=(crRow[at]/255.0f-transform.scale[2])*transform.scale[3];
                uint8_t *destination=outputRow+col*4;
                writeConvertedPixel(destination,&transform,luma[col],cb,cr);
                if (col+1<width)writeConvertedPixel(destination+4,&transform,luma[col+1],cb,cr);
            }
        }
    }
    CVPixelBufferUnlockBaseAddress(pixel,kCVPixelBufferLock_ReadOnly);
    return convertedImage(bytes,width,height);
}

static NSString *const shader=@"#include <metal_stdlib>\n"
    "using namespace metal;\n"
    "struct Vertex { float4 data [[attribute(0)]]; };\n"
    "struct Raster { float4 position [[position]]; float2 uv [[user(locn0)]]; };\n"
    "struct Fragment { float2 uv [[user(locn0)]]; };\n"
    "struct Pixel { float4 color [[color(0)]]; };\n"
    "struct Conversion { float4 scale; float4 red; float4 green; float4 blue; };\n"
    "vertex Raster displayVertex(Vertex input [[stage_in]]) { Raster r = {}; r.position = float4(input.data.xy, 0, 1); r.uv = float2(input.data.z, 1 - input.data.w); return r; }\n"
    "fragment Pixel displayBGRA(Fragment r [[stage_in]], texture2d<float> packed [[texture(0)]], sampler nearest [[sampler(0)]]) { Pixel p = {}; p.color = packed.sample(nearest, r.uv); return p; }\n"
    "fragment Pixel displayNV12(Fragment r [[stage_in]], texture2d<float> y [[texture(0)]], texture2d<float> uv [[texture(1)]], sampler nearest [[sampler(0)]], constant Conversion &c [[buffer(0)]]) { Pixel p = {}; float l = (y.sample(nearest, r.uv).r - c.scale.x) * c.scale.y; float2 chroma = (uv.sample(nearest, r.uv).rg - float2(c.scale.z)) * c.scale.w; float4 v = float4(l, chroma, 0); p.color = float4(dot(c.red, v), dot(c.green, v), dot(c.blue, v), 1); return p; }\n";

static void traceGPU(NSString *message) {
    if (message && getenv("MINE_TRACE_GPU_UI"))
        fprintf(stderr,"mine: AVSampleBufferDisplayLayer: %s\n",message.UTF8String);
}

@interface MineSampleDisplayGPU : NSObject {
    id<MTLDevice> _device;
    id<MTLCommandQueue> _queue;
    id<MTLSamplerState> _sampler;
    MTLBuffer *_vertices;
    MTLRenderPipelineState *_pipelines[2];
    CVMetalTextureCacheRef _cache;
}
- (id)surfaceForPixel:(CVPixelBufferRef)pixel;
@end

@implementation MineSampleDisplayGPU
- (instancetype)init {
    if (!(self=[super init]))return nil;
    _device=MTLCreateSystemDefaultDevice();
    _queue=[_device newCommandQueue];
    if (!_queue || CVMetalTextureCacheCreate(NULL,NULL,_device,NULL,&_cache)) { [self release];return nil; }
    MTLSamplerDescriptor *sampler=[MTLSamplerDescriptor new];
    _sampler=[_device newSamplerStateWithDescriptor:sampler];
    [sampler release];
    const float vertices[]={-1,-1,0,0, 3,-1,2,0, -1,3,0,2};
    _vertices=[_device newBufferWithLength:sizeof(vertices) options:MTLResourceStorageModeShared];
    if (!_sampler || !_vertices.contents) { [self release];return nil; }
    memcpy(_vertices.contents,vertices,sizeof(vertices));
    NSError *error=nil;
    id<MTLLibrary> library=[_device newLibraryWithSource:shader options:nil error:&error];
    if (!library)traceGPU(error.localizedDescription);
    id<MTLFunction> vertex=[library newFunctionWithName:@"displayVertex"];
    for (NSUInteger index=0;index<2 && vertex;++index) {
        id<MTLFunction> fragment=[library newFunctionWithName:index ? @"displayNV12" : @"displayBGRA"];
        if (!fragment)continue;
        MTLRenderPipelineDescriptor *descriptor=[MTLRenderPipelineDescriptor new];
        descriptor.vertexFunction=vertex;
        descriptor.fragmentFunction=fragment;
        descriptor.vertexStride=4*sizeof(float);
        [descriptor mineSetVertexAttributeLocation:0 components:4 offset:0];
        descriptor.colorAttachments[0].pixelFormat=MTLPixelFormatBGRA8Unorm;
        _pipelines[index]=[_device newRenderPipelineStateWithDescriptor:descriptor error:&error];
        if (!_pipelines[index])traceGPU(error.localizedDescription);
        [fragment release];[descriptor release];
    }
    [vertex release];[library release];
    if (!_pipelines[0] && !_pipelines[1]) { [self release];return nil; }
    return self;
}
- (id)surfaceForPixel:(CVPixelBufferRef)pixel {
    BOOL planar=CVPixelBufferGetPlaneCount(pixel)==2;
    size_t width=CVPixelBufferGetWidth(pixel),height=CVPixelBufferGetHeight(pixel);
    if (!_pipelines[planar] || !width || !height)return nil;
    CVMetalTextureRef primary=NULL,secondary=NULL;
    if (CVMetalTextureCacheCreateTextureFromImage(NULL,_cache,pixel,NULL,
        planar ? MTLPixelFormatR8Unorm : MTLPixelFormatBGRA8Unorm,width,height,0,&primary)) {
        traceGPU(@"Metal texture cache could not import the decoded image.");
        return nil;
    }
    if (planar && CVMetalTextureCacheCreateTextureFromImage(NULL,_cache,pixel,NULL,MTLPixelFormatRG8Unorm,
        CVPixelBufferGetWidthOfPlane(pixel,1),CVPixelBufferGetHeightOfPlane(pixel,1),1,&secondary)) {
        traceGPU(@"Metal texture cache could not import the chroma plane.");
        CFRelease(primary);
        return nil;
    }
    IOSurfaceRef surface=IOSurfaceCreate((CFDictionaryRef)@{@"IOSurfaceWidth":@(width),@"IOSurfaceHeight":@(height),
        @"IOSurfaceBytesPerElement":@4,@"IOSurfacePixelFormat":@((uint32_t)'BGRA')});
    MTLTextureDescriptor *target=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
        width:width height:height mipmapped:NO];
    target.usage=MTLTextureUsageRenderTarget;
    MTLTexture *texture=surface ? [_device newTextureWithDescriptor:target iosurface:surface plane:0] : nil;
    MTLCommandBuffer *command=texture ? [_queue commandBuffer] : nil;
    if (command) {
        MTLRenderPassDescriptor *pass=[MTLRenderPassDescriptor renderPassDescriptor];
        pass.colorAttachments[0].texture=texture;
        pass.colorAttachments[0].loadAction=MTLLoadActionClear;
        pass.colorAttachments[0].storeAction=MTLStoreActionStore;
        MTLRenderCommandEncoder *encoder=[command renderCommandEncoderWithDescriptor:pass];
        if (encoder) {
            [encoder setRenderPipelineState:_pipelines[planar]];
            [encoder setVertexBuffer:_vertices offset:0 atIndex:0];
            [encoder setFragmentSamplerState:_sampler atIndex:0];
            [encoder setFragmentTexture:(MTLTexture *)CVMetalTextureGetTexture(primary) atIndex:0];
            if (planar) {
                Conversion values=videoConversion(pixel);
                [encoder setFragmentTexture:(MTLTexture *)CVMetalTextureGetTexture(secondary) atIndex:1];
                [encoder setFragmentBytes:&values length:sizeof(values) atIndex:0];
            }
            [encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
            [encoder endEncoding];
            [command commit];
        } else {
            command=nil;
        }
    }
    [texture release];
    CFRelease(primary);CFRelease(secondary);
    if (!command || command.error) {
        traceGPU(command.error.localizedDescription ?: @"Metal could not encode the video render pass.");
        CFRelease(surface);return nil;
    }
    return [(id)surface autorelease];
}
- (void)dealloc {
    CFRelease(_cache);
    [_pipelines[0] release];[_pipelines[1] release];[_vertices release];
    [_sampler release];[_queue release];[_device release];[super dealloc];
}
@end

@interface MineSampleDisplayFrame : NSObject {
@public CVPixelBufferRef pixel; CMTime time; BOOL immediate;
}
@end
@implementation MineSampleDisplayFrame
- (void)dealloc { CVPixelBufferRelease(pixel);[super dealloc]; }
@end

@interface AVSampleBufferDisplayLayer () {
    NSMutableArray *_pending;
    CALayer *_videoLayer;
    CMTimebaseRef _controlTimebase;
    AVLayerVideoGravity _videoGravity;
    CGSize _imageSize;
    VTDecompressionSessionRef _decoder;
    CMFormatDescriptionRef _decodeFormat;
    MineSampleDisplayGPU *_gpu;
    NSError *_error;
    AVQueuedSampleBufferRenderingStatus _status;
    dispatch_queue_t _requestQueue;
    void (^_requestBlock)(void);
    NSTimer *_timer;
    NSUInteger _queuedCount,_requestGeneration;
    BOOL _displayScheduled,_requestScheduled,_gpuChecked;
}
- (void)mineReceiveImage:(CVPixelBufferRef)pixel time:(CMTime)time immediate:(BOOL)immediate;
- (void)mineDecodeFailed:(OSStatus)status;
- (void)mineScheduleDisplay;
- (void)mineDisplayPending;
@end

static void frameDecoded(void *context,void *frame,OSStatus status,VTDecodeInfoFlags flags,CVImageBufferRef image,CMTime pts,CMTime duration) {
    (void)flags;(void)duration;
    if (status==kVTInvalidSessionErr)return;
    AVSampleBufferDisplayLayer *layer=context;
    if (status)[layer mineDecodeFailed:status];
    else if (image && (uintptr_t)frame!=2)[layer mineReceiveImage:image time:pts immediate:(uintptr_t)frame==1];
}

@implementation AVSampleBufferDisplayLayer
- (instancetype)init {
    if (!(self=[super init]))return nil;
    _pending=[NSMutableArray new];
    _videoLayer=[CALayer new];
    _videoGravity=[AVLayerVideoGravityResizeAspect copy];
    self.masksToBounds=YES;
    [self addSublayer:_videoLayer];
    return self;
}
- (CMTimebaseRef)controlTimebase { @synchronized(self) { return _controlTimebase; } }
- (void)setControlTimebase:(CMTimebaseRef)timebase {
    @synchronized(self) {
        if (_controlTimebase==timebase)return;
        CFRetain(timebase);
        CFRelease(_controlTimebase);
        _controlTimebase=timebase;
        [self mineScheduleDisplay];
    }
}
- (AVLayerVideoGravity)videoGravity { @synchronized(self) { return [[_videoGravity retain] autorelease]; } }
- (void)setVideoGravity:(AVLayerVideoGravity)gravity {
    if (![gravity isEqual:AVLayerVideoGravityResize] && ![gravity isEqual:AVLayerVideoGravityResizeAspect] &&
        ![gravity isEqual:AVLayerVideoGravityResizeAspectFill])return;
    @synchronized(self) {
        if ([_videoGravity isEqual:gravity])return;
        [_videoGravity release];_videoGravity=[gravity copy];
        [self setNeedsLayout];
    }
}
- (void)layoutSublayers {
    [super layoutSublayers];
    @synchronized(self) {
        _videoLayer.frame=fittedFrame(self.bounds,_imageSize,_videoGravity);
    }
}
- (BOOL)isReadyForDisplay { @synchronized(self) { return _videoLayer.contents!=nil; } }
- (BOOL)isReadyForMoreMediaData { @synchronized(self) { return !_error && _pending.count<queueCapacity; } }
- (BOOL)hasSufficientMediaDataForReliablePlaybackStart {
    @synchronized(self) { return _videoLayer.contents || _pending.count!=0; }
}
- (AVQueuedSampleBufferRenderingStatus)status { @synchronized(self) { return _status; } }
- (NSError *)error { @synchronized(self) { return [[_error retain] autorelease]; } }
- (BOOL)requiresFlushToResumeDecoding { return self.status==AVQueuedSampleBufferRenderingStatusFailed; }
- (void)mineDecodeFailed:(OSStatus)status {
    @synchronized(self) {
        if (_error)return;
        _status=AVQueuedSampleBufferRenderingStatusFailed;
        _error=[[NSError alloc] initWithDomain:AVFoundationErrorDomain code:-11821
            userInfo:@{NSUnderlyingErrorKey:[NSError errorWithDomain:NSOSStatusErrorDomain code:status userInfo:nil]}];
        NSError *error=_error;
        dispatch_async(dispatch_get_main_queue(),^{
            [[NSNotificationCenter defaultCenter] postNotificationName:AVSampleBufferDisplayLayerFailedToDecodeNotification
                object:self userInfo:@{AVSampleBufferDisplayLayerFailedToDecodeNotificationErrorKey:error}];
        });
    }
}
- (void)mineScheduleRequest {
    if (!_requestQueue || !_requestBlock || _requestScheduled || !self.readyForMoreMediaData)return;
    _requestScheduled=YES;
    NSUInteger generation=_requestGeneration,queued=_queuedCount;
    dispatch_async(_requestQueue,^{
        @autoreleasepool {
            void (^block)(void)=nil;
            @synchronized(self) {
                if (generation==_requestGeneration && self.readyForMoreMediaData)block=[_requestBlock copy];
            }
            if (block)block();
            [block release];
            @synchronized(self) {
                if (generation==_requestGeneration) {
                    _requestScheduled=NO;
                    if (queued!=_queuedCount)[self mineScheduleRequest];
                }
            }
        }
    });
}
- (void)requestMediaDataWhenReadyOnQueue:(dispatch_queue_t)queue usingBlock:(void (^)(void))block {
    if (!queue || !block)return;
    @synchronized(self) {
        [self stopRequestingMediaData];
        dispatch_retain(queue);_requestQueue=queue;_requestBlock=[block copy];
        [self mineScheduleRequest];
    }
}
- (void)stopRequestingMediaData {
    @synchronized(self) {
        ++_requestGeneration;_requestScheduled=NO;
        [_requestBlock release];_requestBlock=nil;
        if (_requestQueue)dispatch_release(_requestQueue);
        _requestQueue=NULL;
    }
}
- (void)mineScheduleDisplay {
    if (_displayScheduled)return;
    _displayScheduled=YES;
    dispatch_async(dispatch_get_main_queue(),^{ @autoreleasepool { [self mineDisplayPending]; } });
}
- (void)mineReceiveImage:(CVPixelBufferRef)pixel time:(CMTime)time immediate:(BOOL)immediate {
    if (!pixel)return;
    @synchronized(self) {
        if (_error)return;
        MineSampleDisplayFrame *frame=[MineSampleDisplayFrame new];
        frame->pixel=CVPixelBufferRetain(pixel);
        frame->time=time;
        frame->immediate=immediate || !validTime(time);
        if (frame->immediate) {
            [_pending removeAllObjects];
            [_pending addObject:frame];
        } else {
            NSUInteger index=_pending.count;
            while (index) {
                MineSampleDisplayFrame *prior=_pending[index-1];
                if (prior->immediate || CMTimeCompare(prior->time,time)<=0)break;
                --index;
            }
            [_pending insertObject:frame atIndex:index];
        }
        [frame release];
        [self mineScheduleDisplay];
    }
}
- (void)mineDisplayPending {
    @synchronized(self) {
        _displayScheduled=NO;
        [_timer invalidate];[_timer release];_timer=nil;
        if (_error || !_pending.count)return;
        CMTime now=_controlTimebase ? CMTimebaseGetTime(_controlTimebase) : CMClockGetTime(CMClockGetHostTimeClock());
        NSUInteger consumed=0;
        MineSampleDisplayFrame *selected=nil;
        for (MineSampleDisplayFrame *frame in _pending) {
            if (!frame->immediate && CMTimeCompare(frame->time,now)>0)break;
            selected=frame;
            ++consumed;
        }
        if (selected) {
            [selected retain];
            for (NSUInteger index=0;index<consumed;++index)[_pending removeObjectAtIndex:0];
            CVPixelBufferRef pixel=selected->pixel;
            size_t width=CVPixelBufferGetWidth(pixel),height=CVPixelBufferGetHeight(pixel);
            OSType format=CVPixelBufferGetPixelFormatType(pixel);
            IOSurfaceRef existing=CVPixelBufferGetIOSurface(pixel);
            id contents=[(id)existing respondsToSelector:@selector(mineCopyLayerPixels)] ? (id)existing : nil;
            if (!contents && existing && mine_cv_surface_decode_frame(existing) &&
                (format==kCVPixelFormatType_32BGRA || format==kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange ||
                format==kCVPixelFormatType_420YpCbCr8BiPlanarFullRange)) {
                if (!_gpuChecked) { _gpu=[MineSampleDisplayGPU new];_gpuChecked=YES; }
                contents=[_gpu surfaceForPixel:pixel];
            }
            CGImageRef image=NULL;
            if (!contents) {
                if (format==kCVPixelFormatType_32BGRA)image=packedImage(pixel);
                else if (format==kCVPixelFormatType_422YpCbCr8)image=packed422Image(pixel);
                else if (format==kCVPixelFormatType_420YpCbCr8Planar || format==kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange ||
                    format==kCVPixelFormatType_420YpCbCr8BiPlanarFullRange)image=planarImage(pixel);
                contents=(id)image;
            }
            if (contents) {
                BOOL wasReady=_videoLayer.contents!=nil;
                _imageSize=CGSizeMake(width,height);
                [CATransaction begin];
                [CATransaction setDisableActions:YES];
                _videoLayer.frame=fittedFrame(self.bounds,_imageSize,_videoGravity);
                _videoLayer.contents=contents;
                [CATransaction commit];
                if (!wasReady)[[NSNotificationCenter defaultCenter]
                    postNotificationName:AVSampleBufferDisplayLayerReadyForDisplayDidChangeNotification object:self];
            } else {
                [self mineDecodeFailed:kVTVideoDecoderUnsupportedDataFormatErr];
            }
            if (image)CGImageRelease(image);
            [selected release];
            [self mineScheduleRequest];
        }
        if (!_pending.count || _error)return;
        MineSampleDisplayFrame *next=_pending.firstObject;
        double rate=_controlTimebase ? CMTimebaseGetEffectiveRate(_controlTimebase) : 1;
        double delta=CMTimeGetSeconds(CMTimeSubtract(next->time,now));
        double interval=_controlTimebase || !isfinite(delta) ? .05 : fmax(.001,delta);
        if (rate>0 && isfinite(delta))interval=fmax(.001,fmin(interval,delta/rate));
        __weak AVSampleBufferDisplayLayer *owner=self;
        _timer=[[NSTimer timerWithTimeInterval:interval repeats:NO block:^(NSTimer *timer) {
            (void)timer;
            [owner mineDisplayPending];
        }] retain];
        [[NSRunLoop mainRunLoop] addTimer:_timer forMode:NSRunLoopCommonModes];
    }
}
- (void)mineCloseDecoder {
    if (_decoder)VTDecompressionSessionInvalidate(_decoder);
    CFRelease(_decoder);_decoder=NULL;
    CFRelease(_decodeFormat);_decodeFormat=NULL;
}
- (void)enqueueSampleBuffer:(CMSampleBufferRef)sample {
    [self mineEnqueueSampleBuffer:sample immediate:NO];
}
- (BOOL)mineEnqueueSampleBuffer:(CMSampleBufferRef)sample immediate:(BOOL)forceImmediate {
    if (!sample || !CMSampleBufferIsValid(sample))return NO;
    @synchronized(self) {
        if (_error)return NO;
        ++_queuedCount;
        if (CMSampleBufferMakeDataReady(sample))return NO;
        CFArrayRef attachments=CMSampleBufferGetSampleAttachmentsArray(sample,0);
        NSDictionary *flags=attachments && CFArrayGetCount(attachments) ? (id)CFArrayGetValueAtIndex(attachments,0) : nil;
        BOOL immediate=forceImmediate || [flags[(id)kCMSampleAttachmentKey_DisplayImmediately] boolValue];
        BOOL suppress=[flags[@"DoNotDisplay"] boolValue];
        CVPixelBufferRef image=CMSampleBufferGetImageBuffer(sample);
        if (image) {
            if (!suppress)[self mineReceiveImage:image time:CMSampleBufferGetOutputPresentationTimeStamp(sample) immediate:immediate];
            _status=AVQueuedSampleBufferRenderingStatusRendering;
            return YES;
        }
        CMFormatDescriptionRef format=CMSampleBufferGetFormatDescription(sample);
        if (!_decoder || !CMFormatDescriptionEqual(_decodeFormat,format)) {
            [self mineCloseDecoder];
            VTDecompressionOutputCallbackRecord callback={frameDecoded,self};
            NSDictionary *settings=@{(id)kCVPixelBufferMetalCompatibilityKey:@YES};
            OSStatus status=VTDecompressionSessionCreate(NULL,format,NULL,(CFDictionaryRef)settings,&callback,&_decoder);
            if (status) { [self mineDecodeFailed:status];return NO; }
            _decodeFormat=(CMFormatDescriptionRef)CFRetain(format);
        }
        OSStatus status=VTDecompressionSessionDecodeFrame(_decoder,sample,0,(void *)(uintptr_t)(suppress ? 2 : immediate ? 1 : 0),NULL);
        if (status)[self mineDecodeFailed:status];
        else if (!_error)_status=AVQueuedSampleBufferRenderingStatusRendering;
        return status==0;
    }
}
- (void)mineFlushRemovingImage:(BOOL)remove {
    @synchronized(self) {
        [_pending removeAllObjects];
        [self mineCloseDecoder];
        [_error release];_error=nil;
        _status=AVQueuedSampleBufferRenderingStatusUnknown;
        if (remove) {
            void (^clear)(void)=^{
                @synchronized(self) {
                    BOOL wasReady=_videoLayer.contents!=nil;
                    [CATransaction begin];[CATransaction setDisableActions:YES];
                    _videoLayer.contents=nil;[CATransaction commit];
                    if (wasReady)[[NSNotificationCenter defaultCenter]
                        postNotificationName:AVSampleBufferDisplayLayerReadyForDisplayDidChangeNotification object:self];
                }
            };
            if ([NSThread isMainThread])clear();else dispatch_async(dispatch_get_main_queue(),clear);
        }
        [self mineScheduleDisplay];
        [self mineScheduleRequest];
    }
}
- (void)flush { [self mineFlushRemovingImage:NO]; }
- (void)flushAndRemoveImage { [self mineFlushRemovingImage:YES]; }
- (void)dealloc {
    [self stopRequestingMediaData];
    [self mineCloseDecoder];
    [_timer invalidate];[_timer release];[_pending release];[_videoLayer release];
    [_videoGravity release];[_error release];[_gpu release];CFRelease(_controlTimebase);
    [super dealloc];
}
@end
