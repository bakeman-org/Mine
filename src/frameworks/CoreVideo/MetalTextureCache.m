/* SPDX-License-Identifier: MIT -- same-device CV/Metal texture views. */
#import <CoreVideo/CoreVideo.h>
#import <Metal/Metal.h>
#import <mine/pixel_abi.h>
#import <objc/runtime.h>
#include <float.h>
#include <time.h>

CFStringRef const kCVMetalTextureCacheMaximumTextureAgeKey=(CFStringRef)@"MaximumTextureAge";
CFStringRef const kCVMetalTextureUsage=(CFStringRef)@"TextureUsage";
CFStringRef const kCVMetalTextureStorageMode=(CFStringRef)@"TextureStorageMode";

@interface MineCVMetalTexture : NSObject {
@public CVPixelBufferRef pixel;
    MTLTexture *texture;
    size_t plane;
    uintptr_t decodeFrame;
    NSUInteger usage;
    uint64_t created;
}
@end
@implementation MineCVMetalTexture
- (void)dealloc {
    [texture release];
    CVPixelBufferRelease(pixel);
    [super dealloc];
}
@end

/* Four views can pin at most four video layers. Retaining a full second of
 * decoded outputs can otherwise exhaust the same-image DPB lease pool. */
enum { CacheCapacity=4 };
@interface MineCVMetalTextureCache : NSObject {
@public id<MTLDevice> device;
    CFDictionaryRef attributes;
    double maximumAge;
    MineCVMetalTexture *entries[CacheCapacity];
}
@end
@implementation MineCVMetalTextureCache
- (void)dealloc {
    for(unsigned i=0;i<CacheCapacity;i++)[entries[i] release];
    CFRelease(attributes);
    [device release];
    [super dealloc];
}
@end

static BOOL standardAllocator(CFAllocatorRef allocator) {
    return !allocator||allocator==kCFAllocatorSystemDefault;
}
static BOOL validDictionary(CFDictionaryRef dictionary) {
    return !dictionary||[(id)dictionary isKindOfClass:NSDictionary.class];
}
static id option(CFDictionaryRef override,CFDictionaryRef defaults,CFStringRef key) {
    id value=(id)CFDictionaryGetValue(override,key);
    return value?: (id)CFDictionaryGetValue(defaults,key);
}
static BOOL valueAllows(id value,NSUInteger a,NSUInteger b) {
    if(!value)return YES;
    if(![value isKindOfClass:NSNumber.class])return NO;
    double number=[value doubleValue];
    return number==a||number==b;
}

CFTypeID CVMetalTextureCacheGetTypeID(void) {return (CFTypeID)MineCVMetalTextureCache.class;}
CFTypeID CVMetalTextureGetTypeID(void) {return (CFTypeID)MineCVMetalTexture.class;}

CVReturn CVMetalTextureCacheCreate(CFAllocatorRef allocator,CFDictionaryRef cacheAttributes,
                                   id<MTLDevice> device,CFDictionaryRef textureAttributes,
                                   CVMetalTextureCacheRef *out) {
    if(!out)return kCVReturnInvalidArgument;
    *out=NULL;
    if(!standardAllocator(allocator)||!validDictionary(cacheAttributes)||!validDictionary(textureAttributes)||
       ![device respondsToSelector:@selector(newTextureWithDescriptor:iosurface:plane:)])return kCVReturnInvalidArgument;
    id age=option(cacheAttributes,NULL,kCVMetalTextureCacheMaximumTextureAgeKey);
    if(age&&![age isKindOfClass:NSNumber.class])return kCVReturnInvalidArgument;
    double maximumAge=age?[age doubleValue]:1;
    if(!(maximumAge>=0&&maximumAge<=DBL_MAX))return kCVReturnInvalidArgument;
    MineCVMetalTextureCache *cache=[MineCVMetalTextureCache new];
    if(!cache)return kCVReturnAllocationFailed;
    cache->device=[device retain];
    cache->attributes=(CFDictionaryRef)[(id)textureAttributes copy];
    cache->maximumAge=maximumAge;
    *out=(CVMetalTextureCacheRef)cache;
    return kCVReturnSuccess;
}

static MineCVMetalTexture *cached(MineCVMetalTextureCache *cache,CVPixelBufferRef image,size_t plane,NSUInteger usage,uint64_t now) {
    unsigned destination=0;
    MineCVMetalTexture *found=nil;
    for(unsigned i=0;i<CacheCapacity;i++) {
        MineCVMetalTexture *item=cache->entries[i];
        cache->entries[i]=nil;
        if(!item)continue;
        if(cache->maximumAge&&now>=item->created&&(now-item->created)/1e9>=cache->maximumAge) {
            [item release];
        } else if(item->pixel==image&&item->plane==plane&&item->usage==usage) {
            found=item;
        } else {
            cache->entries[destination++]=item;
        }
    }
    if(found) {
        for(unsigned i=destination;i>0;i--)cache->entries[i]=cache->entries[i-1];
        cache->entries[0]=found;
    }
    return found;
}

CVReturn CVMetalTextureCacheCreateTextureFromImage(CFAllocatorRef allocator,CVMetalTextureCacheRef cacheRef,
    CVImageBufferRef image,CFDictionaryRef textureAttributes,size_t format,size_t width,size_t height,size_t plane,
    CVMetalTextureRef *out) {
    if(!out)return kCVReturnInvalidArgument;
    *out=NULL;
    if(!standardAllocator(allocator)||!validDictionary(textureAttributes)||
       ![(id)cacheRef isKindOfClass:MineCVMetalTextureCache.class]||
       ![(id)image isKindOfClass:objc_getClass("MineCVPixel")])return kCVReturnInvalidArgument;
    OSType pixelFormat=CVPixelBufferGetPixelFormatType(image);
    BOOL packed=pixelFormat==kCVPixelFormatType_32BGRA;
    /* A packed image has no plane dimensions. Accept the pair of zero
       dimensions returned by the plane accessors as a whole-image request. */
    if(packed&&!plane&&!width&&!height) {
        width=CVPixelBufferGetWidth(image);
        height=CVPixelBufferGetHeight(image);
    }
    if(!width||!height)return kCVReturnInvalidArgument;
    if(packed)plane=0;
    MineCVMetalTextureCache *cache=(MineCVMetalTextureCache *)cacheRef;
    if(!valueAllows(option(textureAttributes,cache->attributes,kCVMetalTextureStorageMode),MTLStorageModeShared,MTLStorageModeShared))
        return kCVReturnPixelBufferNotMetalCompatible;
    id usageValue=option(textureAttributes,cache->attributes,kCVMetalTextureUsage);
    const NSUInteger packedUsage=MTLTextureUsageShaderRead|MTLTextureUsageRenderTarget;
    if(usageValue&&(![usageValue isKindOfClass:NSNumber.class]||
       [usageValue doubleValue]!=(double)[usageValue unsignedIntegerValue]||
       ([usageValue unsignedIntegerValue]&~packedUsage)))return kCVReturnPixelBufferNotMetalCompatible;
    if(packed?(format!=MTLPixelFormatBGRA8Unorm||width!=CVPixelBufferGetWidth(image)||height!=CVPixelBufferGetHeight(image)):
       ((pixelFormat!=kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange&&pixelFormat!=kCVPixelFormatType_420YpCbCr8BiPlanarFullRange)||
        plane>=2||format!=(plane?MTLPixelFormatRG8Unorm:MTLPixelFormatR8Unorm)||width!=CVPixelBufferGetWidthOfPlane(image,plane)||height!=CVPixelBufferGetHeightOfPlane(image,plane)))
        return kCVReturnPixelBufferNotMetalCompatible;
    IOSurfaceRef surface=CVPixelBufferGetIOSurface(image);
    if(!surface)return kCVReturnPixelBufferNotMetalCompatible;
    @synchronized(cache) {
        uintptr_t decodeFrame=mine_cv_surface_decode_frame(surface);
        if(!packed&&!decodeFrame)return kCVReturnPixelBufferNotMetalCompatible;
        NSUInteger usage=[usageValue unsignedIntegerValue];
        if(!usage)usage=packed&&!decodeFrame ? packedUsage : MTLTextureUsageShaderRead;
        if(decodeFrame&&usage!=MTLTextureUsageShaderRead)return kCVReturnPixelBufferNotMetalCompatible;
        uint64_t now=clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);
        MineCVMetalTexture *wrapped=cached(cache,image,plane,usage,now);
        if(wrapped&&wrapped->decodeFrame!=decodeFrame)return kCVReturnPixelBufferNotMetalCompatible;
        if(!wrapped) {
            Class descriptorClass=objc_getClass("MTLTextureDescriptor");
            MTLTextureDescriptor *descriptor=[descriptorClass texture2DDescriptorWithPixelFormat:format width:width height:height mipmapped:NO];
            if(!descriptor)return kCVReturnPixelBufferNotMetalCompatible;
            descriptor.storageMode=MTLStorageModeShared;
            descriptor.usage=usage;
            MTLTexture *metal=[cache->device newTextureWithDescriptor:descriptor iosurface:surface plane:plane];
            if(!metal)return kCVReturnPixelBufferNotMetalCompatible;
            wrapped=[MineCVMetalTexture new];
            if(!wrapped){[metal release];return kCVReturnAllocationFailed;}
            wrapped->pixel=CVPixelBufferRetain(image);
            wrapped->texture=metal;
            wrapped->plane=plane;
            wrapped->decodeFrame=decodeFrame;
            wrapped->usage=usage;
            wrapped->created=now;
            [cache->entries[CacheCapacity-1] release];
            for(unsigned i=CacheCapacity-1;i>0;i--)cache->entries[i]=cache->entries[i-1];
            cache->entries[0]=wrapped;
        }
        *out=(CVMetalTextureRef)[wrapped retain];
    }
    return kCVReturnSuccess;
}

void CVMetalTextureCacheFlush(CVMetalTextureCacheRef cacheRef,CVOptionFlags options) {
    (void)options;
    if(![(id)cacheRef isKindOfClass:MineCVMetalTextureCache.class])return;
    MineCVMetalTextureCache *cache=(MineCVMetalTextureCache *)cacheRef;
    @synchronized(cache) {
        for(unsigned i=0;i<CacheCapacity;i++) {
            [cache->entries[i] release];
            cache->entries[i]=nil;
        }
    }
}

MTLTexture *CVMetalTextureGetTexture(CVMetalTextureRef value) {
    return [(id)value isKindOfClass:MineCVMetalTexture.class]?((MineCVMetalTexture *)value)->texture:nil;
}
Boolean CVMetalTextureIsFlipped(CVMetalTextureRef value) {
    /* Imported image rows begin at the top, with no additional transform. */
    return [(id)value isKindOfClass:MineCVMetalTexture.class];
}
void CVMetalTextureGetCleanTexCoords(CVMetalTextureRef value,float ll[2],float lr[2],float ur[2],float ul[2]) {
    if(![(id)value isKindOfClass:MineCVMetalTexture.class])return;
    if(ll){ll[0]=0;ll[1]=1;}
    if(lr){lr[0]=1;lr[1]=1;}
    if(ur){ur[0]=1;ur[1]=0;}
    if(ul){ul[0]=0;ul[1]=0;}
}
