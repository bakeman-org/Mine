/* SPDX-License-Identifier: MIT -- ImageIO decode followed by a Metal texture upload. */
#import <MetalKit/MTKTextureLoader.h>
#import <ImageIO/ImageIO.h>
#import <CoreGraphics/CoreGraphics.h>
#import "../CoreGraphics/MineImageInternal.h"
#include <stdlib.h>
#include <string.h>

NSString *const MTKTextureLoaderErrorDomain = @"MTKTextureLoaderErrorDomain";
NSString *const MTKTextureLoaderErrorKey = @"MTKTextureLoaderErrorKey";
#define OPTION(suffix) MTKTextureLoaderOption const MTKTextureLoaderOption##suffix = @"MTKTextureLoaderOption" #suffix
OPTION(SRGB);
OPTION(GenerateMipmaps);
OPTION(AllocateMipmaps);
OPTION(TextureUsage);
OPTION(TextureCPUCacheMode);
OPTION(TextureStorageMode);
OPTION(Origin);
OPTION(CubeLayout);
#undef OPTION
MTKTextureLoaderOrigin const MTKTextureLoaderOriginTopLeft = @"MTKTextureLoaderOriginTopLeft";
MTKTextureLoaderOrigin const MTKTextureLoaderOriginBottomLeft = @"MTKTextureLoaderOriginBottomLeft";
MTKTextureLoaderOrigin const MTKTextureLoaderOriginFlippedVertically = @"MTKTextureLoaderOriginFlippedVertically";

static MTLTexture *loadError(NSError **error, NSString *description) {
    if (error) *error = [NSError errorWithDomain:MTKTextureLoaderErrorDomain code:0
        userInfo:@{NSLocalizedDescriptionKey:description, MTKTextureLoaderErrorKey:description}];
    return nil;
}

static BOOL numericOptions(NSDictionary *options) {
    for (NSString *key in @[MTKTextureLoaderOptionSRGB, MTKTextureLoaderOptionGenerateMipmaps,
        MTKTextureLoaderOptionAllocateMipmaps, MTKTextureLoaderOptionTextureUsage,
        MTKTextureLoaderOptionTextureCPUCacheMode, MTKTextureLoaderOptionTextureStorageMode]) {
        id value = options[key];
        if (value && ![value isKindOfClass:NSNumber.class]) return NO;
    }
    return YES;
}

@implementation MTKTextureLoader
@synthesize device = _device;
- (instancetype)initWithDevice:(id<MTLDevice>)device {
    if ((self = [super init])) {
        if (!device) { [self release]; return nil; }
        _device = [device retain];
    }
    return self;
}
- (void)dealloc { [_device release]; [super dealloc]; }

- (MTLTexture *)newTextureWithCGImage:(CGImageRef)image options:(NSDictionary *)options error:(NSError **)error {
    if (error) *error = nil;
    if (!image || CFGetTypeID(image) != CGImageGetTypeID() ||
        (options && ![options isKindOfClass:NSDictionary.class]) || !numericOptions(options))
        return loadError(error, @"Invalid image or texture loading options");
    if ([options[MTKTextureLoaderOptionGenerateMipmaps] boolValue] ||
        [options[MTKTextureLoaderOptionAllocateMipmaps] boolValue] || options[MTKTextureLoaderOptionCubeLayout])
        return loadError(error, @"This texture loader supports a single two-dimensional mip level");
    NSString *origin = options[MTKTextureLoaderOptionOrigin];
    BOOL flip = [origin isEqual:MTKTextureLoaderOriginFlippedVertically] ||
                [origin isEqual:MTKTextureLoaderOriginBottomLeft];
    if (origin && !flip && ![origin isEqual:MTKTextureLoaderOriginTopLeft])
        return loadError(error, @"Invalid texture origin");
    CGColorSpaceRef imageSpace = CGImageGetColorSpace(image);
    NSString *spaceName = (NSString *)CGColorSpaceGetName(imageSpace);
    BOOL sourceLinear = [spaceName isEqual:(id)kCGColorSpaceLinearSRGB] ||
        [spaceName isEqual:(id)kCGColorSpaceExtendedLinearSRGB];
    NSNumber *encoding = options[MTKTextureLoaderOptionSRGB];
    BOOL srgb = encoding ? encoding.boolValue : !sourceLinear;
    NSNumber *storageValue = options[MTKTextureLoaderOptionTextureStorageMode];
    NSNumber *usageValue = options[MTKTextureLoaderOptionTextureUsage];
    NSUInteger storage = storageValue ? storageValue.unsignedIntegerValue : MTLStorageModeManaged;
    NSUInteger cache = [options[MTKTextureLoaderOptionTextureCPUCacheMode] unsignedIntegerValue];
    NSUInteger usage = usageValue ? usageValue.unsignedIntegerValue : MTLTextureUsageShaderRead;
    if (!usage) usage = MTLTextureUsageShaderRead;
    if (storage > MTLStorageModePrivate || cache > MTLCPUCacheModeWriteCombined ||
        (usage & ~(MTLTextureUsageShaderRead | MTLTextureUsageRenderTarget | MTLTextureUsageShaderWrite)) ||
        (srgb && usage != MTLTextureUsageShaderRead))
        return loadError(error, @"The requested usage or storage mode is unavailable");
    size_t width = CGImageGetWidth(image), height = CGImageGetHeight(image), row, bytes;
    if (!width || !height || __builtin_mul_overflow(width, 4UL, &row) ||
        __builtin_mul_overflow(row, height, &bytes))
        return loadError(error, @"Image dimensions exceed texture capacity");
    MTLTextureDescriptor *descriptor = [MTLTextureDescriptor
        texture2DDescriptorWithPixelFormat:srgb ? MTLPixelFormatRGBA8Unorm_sRGB : MTLPixelFormatRGBA8Unorm
        width:width height:height mipmapped:NO];
    descriptor.storageMode = storage;
    descriptor.usage = usage;
    descriptor.resourceOptions = (storage << 4) | cache;
    MTLTexture *texture = [_device newTextureWithDescriptor:descriptor];
    if (!texture) return loadError(error, @"The device could not allocate the texture");
    MTLBuffer *staging = [_device newBufferWithLength:bytes options:MTLResourceStorageModeShared];
    id<MTLCommandQueue> queue = [_device newCommandQueue];
    CGColorSpaceRef target = CGColorSpaceCreateWithName(sourceLinear ? kCGColorSpaceLinearSRGB : kCGColorSpaceSRGB);
    size_t decoded = 0;
    unsigned char *pixels = target ? mine_cgimage_copy_rgba8_in_space(image, target, &decoded) : NULL;
    CGColorSpaceRelease(target);
    if (!pixels || decoded != bytes || !staging.contents || !queue) {
        free(pixels); [staging release]; [queue release]; [texture release];
        return loadError(error, @"The image could not be decoded into upload storage");
    }
    unsigned char *output = staging.contents;
    for (size_t y = 0; y < height; y++)
        memcpy(output + y*row, pixels + (flip ? height-1-y : y)*row, row);
    free(pixels);
    MTLCommandBuffer *command = [queue commandBuffer];
    id<MTLBlitCommandEncoder> blit = [command blitCommandEncoder];
    if (blit) {
        [blit copyFromBuffer:staging sourceOffset:0 sourceBytesPerRow:row sourceBytesPerImage:0
            sourceSize:MTLSizeMake(width,height,1) toTexture:texture destinationSlice:0 destinationLevel:0
            destinationOrigin:(MTLOrigin){0,0,0}];
        [blit endEncoding];
        [command commit];
        if (!command.error) [command waitUntilCompleted];
    }
    [staging release]; [queue release];
    if (!blit || command.error) {
        [texture release];
        return loadError(error, command.error.localizedDescription ?: @"The device could not upload the texture");
    }
    return texture;
}

- (MTLTexture *)textureFromSource:(CGImageSourceRef)source options:(NSDictionary *)options error:(NSError **)error {
    CGImageRef image = source ? CGImageSourceCreateImageAtIndex(source, 0, NULL) : NULL;
    if (source) CFRelease(source);
    if (!image) return loadError(error, @"Unable to decode the texture image");
    MTLTexture *texture = [self newTextureWithCGImage:image options:options error:error];
    CGImageRelease(image);
    return [texture autorelease];
}
- (MTLTexture *)newTextureWithData:(NSData *)data options:(NSDictionary *)options error:(NSError **)error {
    CGImageSourceRef source = [data isKindOfClass:NSData.class] ? CGImageSourceCreateWithData((CFDataRef)data, NULL) : NULL;
    return [[self textureFromSource:source options:options error:error] retain];
}
- (MTLTexture *)newTextureWithContentsOfURL:(NSURL *)URL options:(NSDictionary *)options error:(NSError **)error {
    CGImageSourceRef source = [URL isKindOfClass:NSURL.class] ? CGImageSourceCreateWithURL((CFURLRef)URL, NULL) : NULL;
    return [[self textureFromSource:source options:options error:error] retain];
}

- (void)newTextureWithCGImage:(CGImageRef)image options:(NSDictionary *)options completionHandler:(MTKTextureLoaderCallback)completion {
    if (!completion) return;
    if (image) CGImageRetain(image);
    NSDictionary *snapshot = [options copy];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        @autoreleasepool {
            NSError *error = nil;
            MTLTexture *texture = [self newTextureWithCGImage:image options:snapshot error:&error];
            if (image) CGImageRelease(image);
            completion([texture autorelease], error);
        }
    });
    [snapshot release];
}
- (void)newTextureWithData:(NSData *)data options:(NSDictionary *)options completionHandler:(MTKTextureLoaderCallback)completion {
    if (!completion) return;
    NSDictionary *snapshot = [options copy];
    NSData *input = [data copy];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        @autoreleasepool {
            NSError *error = nil;
            MTLTexture *texture = [self newTextureWithData:input options:snapshot error:&error];
            completion([texture autorelease], error);
        }
    });
    [snapshot release]; [input release];
}
- (void)newTextureWithContentsOfURL:(NSURL *)URL options:(NSDictionary *)options completionHandler:(MTKTextureLoaderCallback)completion {
    if (!completion) return;
    NSDictionary *snapshot = [options copy];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        @autoreleasepool {
            NSError *error = nil;
            MTLTexture *texture = [self newTextureWithContentsOfURL:URL options:snapshot error:&error];
            completion([texture autorelease], error);
        }
    });
    [snapshot release];
}
@end
