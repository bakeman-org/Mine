/* SPDX-License-Identifier: MIT -- CGL share-group texture cache for packed buffers. */
#import <CoreVideo/CoreVideo.h>
#import <Foundation/NSDictionary.h>
#import <mine/opengl_abi.h>
#import <mine/pixel_abi.h>
#import <objc/runtime.h>

enum { IdleTextureCapacity = 4 };

@interface NSObject (MineCVOpenGLSurface)
- (uint64_t)mineSurfaceOpenGLCommand;
@end

@interface MineCVGLTexturePool : NSObject {
@public
    CGLContextObj context;
    uintptr_t idle[IdleTextureCapacity];
    unsigned count;
    BOOL closed;
}
- (uintptr_t)takeTexture;
- (void)recycleTexture:(uintptr_t)texture;
- (void)purgeClosing:(BOOL)closing;
@end

@implementation MineCVGLTexturePool
- (uintptr_t)takeTexture {
    @synchronized (self) {
        return count ? idle[--count] : 0;
    }
}
- (void)recycleTexture:(uintptr_t)texture {
    if (!texture) return;
    @synchronized (self) {
        if (!closed && count < IdleTextureCapacity) {
            idle[count++] = texture;
            return;
        }
    }
    mine_host_cgl_cv_texture_release(context, texture);
}
- (void)purgeClosing:(BOOL)closing {
    uintptr_t retired[IdleTextureCapacity];
    unsigned used = 0;
    @synchronized (self) {
        if (closing) closed = YES;
        while (count) retired[used++] = idle[--count];
    }
    for (unsigned i = 0; i < used; ++i)
        mine_host_cgl_cv_texture_release(context, retired[i]);
}
- (void)dealloc {
    [self purgeClosing:YES];
    mine_cgl_release(context);
    [super dealloc];
}
@end

@interface MineCVOpenGLTextureCache : NSObject {
@public
    MineCVGLTexturePool *pool;
}
@end

@implementation MineCVOpenGLTextureCache
- (void)dealloc {
    [pool purgeClosing:YES];
    [pool release];
    [super dealloc];
}
@end

@interface MineCVOpenGLTexture : NSObject {
@public
    MineCVGLTexturePool *pool;
    CVPixelBufferRef pixel;
    uintptr_t texture;
    GLuint name;
    BOOL shared;
}
@end

@implementation MineCVOpenGLTexture
- (void)dealloc {
    if (shared) mine_host_cgl_cv_texture_release(pool->context, texture);
    else [pool recycleTexture:texture];
    [pool release];
    CVPixelBufferRelease(pixel);
    [super dealloc];
}
@end

static BOOL standardAllocator(CFAllocatorRef allocator) {
    return !allocator || allocator == kCFAllocatorSystemDefault;
}

static BOOL noOptions(CFDictionaryRef options) {
    return !options || ([(id)options isKindOfClass:NSDictionary.class] && ![(NSDictionary *)options count]);
}

CFTypeID CVOpenGLTextureCacheGetTypeID(void) {
    return (CFTypeID)MineCVOpenGLTextureCache.class;
}
CVOpenGLTextureCacheRef CVOpenGLTextureCacheRetain(CVOpenGLTextureCacheRef value) {
    return value ? (CVOpenGLTextureCacheRef)CFRetain(value) : NULL;
}
void CVOpenGLTextureCacheRelease(CVOpenGLTextureCacheRef value) {
    if (value) CFRelease(value);
}

CFTypeID CVOpenGLTextureGetTypeID(void) {
    return (CFTypeID)MineCVOpenGLTexture.class;
}

CVReturn CVOpenGLTextureCacheCreate(CFAllocatorRef allocator, CFDictionaryRef cacheOptions,
    CGLContextObj context, CGLPixelFormatObj format, CFDictionaryRef textureOptions,
    CVOpenGLTextureCacheRef *out) {
    if (!out) return kCVReturnInvalidArgument;
    *out = NULL;
    if (!standardAllocator(allocator) || !noOptions(cacheOptions) || !noOptions(textureOptions) ||
        !context || !format || mine_cgl_format_get(context) != format)
        return kCVReturnInvalidArgument;
    MineCVOpenGLTextureCache *cache = [MineCVOpenGLTextureCache new];
    if (!cache) return kCVReturnAllocationFailed;
    cache->pool = [MineCVGLTexturePool new];
    if (!cache->pool) {
        [cache release];
        return kCVReturnAllocationFailed;
    }
    cache->pool->context = mine_cgl_retain(context);
    *out = (CVOpenGLTextureCacheRef)cache;
    return kCVReturnSuccess;
}

CVReturn CVOpenGLTextureCacheCreateTextureFromImage(CFAllocatorRef allocator, CVOpenGLTextureCacheRef cacheRef,
    CVImageBufferRef image, CFDictionaryRef options, CVOpenGLTextureRef *out) {
    if (!out) return kCVReturnInvalidArgument;
    *out = NULL;
    if (!standardAllocator(allocator) || !noOptions(options) ||
        ![(id)cacheRef isKindOfClass:MineCVOpenGLTextureCache.class] ||
        ![(id)image isKindOfClass:objc_getClass("MineCVPixel")])
        return kCVReturnInvalidArgument;

    // The desktop API returns one complete image, without a plane selector.
    // Hardware inputs must not enter the CPU snapshot path.
    if (CVPixelBufferGetPixelFormatType(image) != kCVPixelFormatType_32BGRA ||
        CVPixelBufferIsPlanar(image))
        return kCVReturnPixelBufferNotOpenGLCompatible;
    IOSurfaceRef surface = CVPixelBufferGetIOSurface(image);
    if (!surface || mine_cv_surface_decode_frame(surface))
        return kCVReturnPixelBufferNotOpenGLCompatible;

    MineCVOpenGLTexture *value = [MineCVOpenGLTexture new];
    if (!value) return kCVReturnAllocationFailed;
    value->pool = [((MineCVOpenGLTextureCache *)cacheRef)->pool retain];
    value->pixel = CVPixelBufferRetain(image);
    @synchronized ((id)surface) {
        if ([(id)surface respondsToSelector:@selector(mineSurfaceOpenGLCommand)]) {
            uint64_t command = [(id)surface mineSurfaceOpenGLCommand];
            if (command && !mine_host_cgl_cv_texture_import(value->pool->context, command,
                                                           &value->texture, &value->name)) {
                value->shared = YES;
                *out = (CVOpenGLTextureRef)value;
                return kCVReturnSuccess;
            }
        }
    }
    CVReturn lock = CVPixelBufferLockBaseAddress(image, kCVPixelBufferLock_ReadOnly);
    if (lock != kCVReturnSuccess) {
        [value release];
        return lock;
    }

    mine_cv_plane plane;
    CGLError status = kCGLBadValue;
    if (!mine_cv_surface_get_plane(surface, 0, &plane) && plane.bytes_per_element == 4 &&
        plane.width && plane.height && plane.width <= 16384 && plane.height <= 16384) {
        value->texture = [value->pool takeTexture];
        status = mine_host_cgl_cv_texture_write(value->pool->context, (GLsizei)plane.width,
            (GLsizei)plane.height, plane.data, plane.bytes_per_row, &value->texture, &value->name);
    }
    CVPixelBufferUnlockBaseAddress(image, kCVPixelBufferLock_ReadOnly);
    if (status) {
        mine_host_cgl_cv_texture_release(value->pool->context, value->texture);
        value->texture = 0;
        [value release];
        if (status == kCGLBadAlloc) return kCVReturnAllocationFailed;
        if (status == kCGLBadState) return kCVReturnError;
        return kCVReturnPixelBufferNotOpenGLCompatible;
    }

    *out = (CVOpenGLTextureRef)value;
    return kCVReturnSuccess;
}

void CVOpenGLTextureCacheFlush(CVOpenGLTextureCacheRef cache, CVOptionFlags options) {
    if (!options && [(id)cache isKindOfClass:MineCVOpenGLTextureCache.class])
        [((MineCVOpenGLTextureCache *)cache)->pool purgeClosing:NO];
}

GLenum CVOpenGLTextureGetTarget(CVOpenGLTextureRef value) {
    return [(id)value isKindOfClass:MineCVOpenGLTexture.class] ? GL_TEXTURE_RECTANGLE : 0;
}

GLuint CVOpenGLTextureGetName(CVOpenGLTextureRef value) {
    return [(id)value isKindOfClass:MineCVOpenGLTexture.class] ? ((MineCVOpenGLTexture *)value)->name : 0;
}

CVOpenGLTextureRef CVOpenGLTextureRetain(CVOpenGLTextureRef value) {
    return value ? (CVOpenGLTextureRef)CFRetain(value) : NULL;
}

void CVOpenGLTextureRelease(CVOpenGLTextureRef value) {
    if (value) CFRelease(value);
}
