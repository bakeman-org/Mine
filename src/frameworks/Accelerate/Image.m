/* SPDX-License-Identifier: MIT */
#import <Accelerate/vImage.h>
#import <Foundation/Foundation.h>
#import <CoreVideo/CoreVideo.h>
#import "../CoreGraphics/MineDataProvider.h"
#import "../CoreGraphics/MineColorInternal.h"
#include <math.h>
#include <mine/half.h>
#include <stdlib.h>
#include <string.h>

static vImage_Error checkBuffer(const vImage_Buffer *b, size_t pixelBytes, bool requireData) {
    if (!b) return kvImageNullPointerArgument;
    if (!b->height || !b->width) return kvImageNoError;
    if (requireData && !b->data) return kvImageInvalidParameter;
    if (b->width > SIZE_MAX / pixelBytes || b->rowBytes < b->width * pixelBytes ||
        b->height > SIZE_MAX / b->rowBytes) return kvImageInvalidRowBytes;
    return kvImageNoError;
}
static bool overlaps(const vImage_Buffer *a, const vImage_Buffer *b) {
    if (!a->width || !a->height || !b->width || !b->height) return false;
    uintptr_t left = (uintptr_t)a->data, right = (uintptr_t)b->data;
    return left <= right ? right - left < a->height * a->rowBytes : left - right < b->height * b->rowBytes;
}
static vImage_Error permute(const vImage_Buffer *src, const vImage_Buffer *dst, const uint8_t map[4],
                            vImage_Flags flags, size_t componentBytes) {
    if (!src || !dst || !map) return kvImageNullPointerArgument;
    if (flags & ~kvImageDoNotTile) return kvImageUnknownFlagsBit;
    for (unsigned i = 0; i < 4; i++) if (map[i] > 3) return kvImageInvalidParameter;
    if (src->width < dst->width || src->height < dst->height) return kvImageRoiLargerThanInputBuffer;
    size_t pixelBytes = 4 * componentBytes;
    vImage_Error error = checkBuffer(src, pixelBytes, true);
    if (error) return error;
    error = checkBuffer(dst, pixelBytes, true);
    if (error) return error;
    if (overlaps(src, dst) && (src->data != dst->data || src->rowBytes < dst->rowBytes ||
        (src->rowBytes != dst->rowBytes && !(flags & kvImageDoNotTile)))) return kvImageOutOfPlaceOperationRequired;
    for (size_t y = 0; y < dst->height; y++) {
        const uint8_t *input = (const uint8_t *)src->data + y * src->rowBytes;
        uint8_t *output = (uint8_t *)dst->data + y * dst->rowBytes;
        for (size_t x = 0; x < dst->width; x++) {
            if (componentBytes == 1) {
                uint8_t sample[4] = {input[map[0]], input[map[1]], input[map[2]], input[map[3]]};
                memcpy(output, sample, sizeof(sample));
            } else {
                uint32_t sample[4], result[4];
                memcpy(sample, input, sizeof(sample));
                for (unsigned c = 0; c < 4; c++) result[c] = sample[map[c]];
                memcpy(output, result, sizeof(result));
            }
            input += pixelBytes; output += pixelBytes;
        }
    }
    return kvImageNoError;
}
vImage_Error vImagePermuteChannels_ARGB8888(const vImage_Buffer *s, const vImage_Buffer *d, const uint8_t map[4], vImage_Flags flags) {
    return permute(s, d, map, flags, 1);
}
vImage_Error vImagePermuteChannels_ARGBFFFF(const vImage_Buffer *s, const vImage_Buffer *d, const uint8_t map[4], vImage_Flags flags) {
    return permute(s, d, map, flags, sizeof(float));
}
vImage_Error vImageHistogramCalculation_ARGBFFFF(const vImage_Buffer *src, vImagePixelCount *histograms[4],
                                                unsigned bins, float low, float high, vImage_Flags flags) {
    if (!src || !histograms) return kvImageNullPointerArgument;
    if (!bins || !(high >= low)) return kvImageInvalidParameter;
    if (flags & ~(kvImageDoNotTile | kvImageLeaveAlphaUnchanged)) return kvImageUnknownFlagsBit;
    unsigned first = (flags & kvImageLeaveAlphaUnchanged) ? 1 : 0;
    for (unsigned c = first; c < 4; c++) if (!histograms[c]) return kvImageNullPointerArgument;
    vImage_Error error = checkBuffer(src, 4 * sizeof(float), true);
    if (error) return error;
    for (unsigned c = first; c < 4; c++) memset(histograms[c], 0, (size_t)bins * sizeof(vImagePixelCount));
    double scale = high > low ? (double)bins / ((double)high - low) : 0;
    for (size_t y = 0; y < src->height; y++) {
        const uint8_t *pixel = (const uint8_t *)src->data + y * src->rowBytes;
        for (size_t x = 0; x < src->width; x++, pixel += 4 * sizeof(float)) {
            float sample[4]; memcpy(sample, pixel, sizeof(sample));
            for (unsigned c = first; c < 4; c++) {
                unsigned bin = 0;
                if (sample[c] > low) {
                    double value = ((double)sample[c] - low) * scale;
                    bin = sample[c] >= high || value >= bins ? bins - 1 : (unsigned)value;
                }
                histograms[c][bin]++;
            }
        }
    }
    return kvImageNoError;
}

typedef struct {
    unsigned channels, components, bytes, colorIndex, alphaIndex, alignment;
    bool hasAlpha, premultiplied, reversed, floating, bigEndian;
    double decode[6];
} PixelFormat;
@interface MineVImageConverter : NSObject {
@public
    PixelFormat input, output;
    CGColorConversionInfoRef transform;
    double background[3];
    bool identity;
}
@end
@implementation MineVImageConverter
- (void)dealloc { if (transform) CFRelease(transform); [super dealloc]; }
@end

@interface MineVImageCVFormat : NSObject {
@public
    uint32_t pixelFormat;
    CGColorSpaceRef colorSpace;
    CFStringRef chromaSiting;
    vImage_ARGBToYpCbCrMatrix matrix;
    BOOL hasMatrix, opaque;
}
@end
@implementation MineVImageCVFormat
- (void)dealloc {
    if (chromaSiting) CFRelease(chromaSiting);
    CGColorSpaceRelease(colorSpace);
    [super dealloc];
}
@end

vImageCVImageFormatRef vImageCVImageFormat_Create(uint32_t pixelFormat, const vImage_ARGBToYpCbCrMatrix *matrix,
    CFStringRef chromaSiting, CGColorSpaceRef colorSpace, int32_t alphaIsOne) {
    if (!pixelFormat) return NULL;
    MineVImageCVFormat *format = [MineVImageCVFormat new];
    if (!format) return NULL;
    format->pixelFormat = pixelFormat;
    format->colorSpace = CGColorSpaceRetain(colorSpace);
    format->chromaSiting = chromaSiting ? (CFStringRef)CFRetain(chromaSiting) : NULL;
    format->opaque = alphaIsOne == 1;
    if (matrix) {
        format->matrix = *matrix;
        format->hasMatrix = YES;
    }
    return (vImageCVImageFormatRef)format;
}
vImageCVImageFormatRef vImageCVImageFormat_CreateWithCVPixelBuffer(CVPixelBufferRef pixel) {
    if (!pixel) return NULL;
    CFStringRef matrix=(CFStringRef)CVBufferGetAttachment(pixel,kCVImageBufferYCbCrMatrixKey,NULL);
    const vImage_ARGBToYpCbCrMatrix *values=NULL;
    if (matrix && CFEqual(matrix,kCVImageBufferYCbCrMatrix_ITU_R_601_4)) values=kvImage_ARGBToYpCbCrMatrix_ITU_R_601_4;
    if (matrix && CFEqual(matrix,kCVImageBufferYCbCrMatrix_ITU_R_709_2)) values=kvImage_ARGBToYpCbCrMatrix_ITU_R_709_2;
    return vImageCVImageFormat_Create(CVPixelBufferGetPixelFormatType(pixel),values,
        (CFStringRef)CVBufferGetAttachment(pixel,kCVImageBufferChromaLocationTopFieldKey,NULL),
        CVImageBufferGetColorSpace(pixel),0);
}
void vImageCVImageFormat_Release(vImageCVImageFormatRef value) { [(id)value release]; }
vImage_Error vImageCVImageFormat_SetColorSpace(vImageCVImageFormatRef value,CGColorSpaceRef space) {
    if (![(id)value isKindOfClass:MineVImageCVFormat.class]) return kvImageInvalidImageFormat;
    if (space && CFGetTypeID(space)!=CGColorSpaceGetTypeID()) return kvImageInvalidParameter;
    MineVImageCVFormat *format=(id)value;
    CGColorSpaceRetain(space); CGColorSpaceRelease(format->colorSpace); format->colorSpace=space;
    return 0;
}

static vImage_Error parseFormat(const vImage_CGImageFormat *source, CGColorSpaceRef space, PixelFormat *out) {
    if (!source) return kvImageNullPointerArgument;
    if (source->version > 1 || source->renderingIntent < 0 || source->renderingIntent > kCGRenderingIntentSaturation)
        return kvImageInvalidImageFormat;
    CGColorSpaceModel model = CGColorSpaceGetModel(space);
    if (model != kCGColorSpaceModelRGB && model != kCGColorSpaceModelMonochrome) return kvImageUnsupportedConversion;
    out->channels = model == kCGColorSpaceModelRGB ? 3 : 1;
    CGBitmapInfo info = source->bitmapInfo;
    if (info & ~(kCGBitmapAlphaInfoMask | kCGBitmapByteOrderMask | kCGBitmapFloatComponents)) return kvImageInvalidImageFormat;
    unsigned alpha = info & kCGBitmapAlphaInfoMask;
    if (alpha > kCGImageAlphaNoneSkipFirst) return kvImageUnsupportedConversion;
    out->components = out->channels + (alpha != kCGImageAlphaNone);
    out->floating = (info & kCGBitmapFloatComponents) != 0;
    unsigned bits = source->bitsPerComponent;
    if (bits != 8 && bits != 16 && bits != 32) return kvImageUnsupportedConversion;
    if ((out->floating && bits == 8) || (!out->floating && bits == 32)) return kvImageUnsupportedConversion;
    if (bits * out->components != source->bitsPerPixel) return kvImageInvalidImageFormat;
    out->bytes = bits / 8;
    out->hasAlpha = alpha >= kCGImageAlphaPremultipliedLast && alpha <= kCGImageAlphaFirst;
    out->premultiplied = alpha == kCGImageAlphaPremultipliedFirst || alpha == kCGImageAlphaPremultipliedLast;
    out->colorIndex = alpha == kCGImageAlphaFirst || alpha == kCGImageAlphaPremultipliedFirst || alpha == kCGImageAlphaNoneSkipFirst;
    out->alphaIndex = out->colorIndex == 1 ? 0 : out->channels;
    unsigned order = info & kCGBitmapByteOrderMask;
    unsigned word = order == kCGBitmapByteOrderDefault ? 1 :
                    (order == kCGBitmapByteOrder16Little || order == kCGBitmapByteOrder16Big) ? 2 :
                    (order == kCGBitmapByteOrder32Little || order == kCGBitmapByteOrder32Big) ? 4 : 0;
    if (!word || (word > 1 && word != (out->bytes == 1 ? out->components : out->bytes))) return kvImageInvalidImageFormat;
    out->alignment = word;
    out->reversed = out->bytes == 1 && (order == kCGBitmapByteOrder16Little || order == kCGBitmapByteOrder32Little);
    out->bigEndian = order == kCGBitmapByteOrder16Big || order == kCGBitmapByteOrder32Big;
    for (unsigned c = 0; c < out->channels; c++) {
        out->decode[2*c] = source->decode ? source->decode[2*c] : 0;
        out->decode[2*c+1] = source->decode ? source->decode[2*c+1] : 1;
    }
    return kvImageNoError;
}

static vImageConverterRef createConverter(CGColorConversionInfoRef provided, const vImage_CGImageFormat *input,
                                         const vImage_CGImageFormat *output, const CGFloat *background,
                                         vImage_Flags flags, vImage_Error *result) {
    vImage_Error error = kvImageNoError;
    MineVImageConverter *converter = nil;
    CGColorSpaceRef fallback = NULL;
    if (!input || !output) error = kvImageNullPointerArgument;
    else if (flags & ~(kvImageDoNotTile | kvImagePrintDiagnosticsToConsole | kvImageHDRContent)) error = kvImageUnknownFlagsBit;
    if (!error) {
        if (!input->colorSpace || !output->colorSpace) fallback = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        CGColorSpaceRef src = input->colorSpace ?: fallback, dst = output->colorSpace ?: fallback;
        converter = [MineVImageConverter new];
        if (!converter) error = kvImageMemoryAllocationError;
        if (!error) error = parseFormat(input, src, &converter->input);
        if (!error) error = parseFormat(output, dst, &converter->output);
        if (!error) {
            if (provided && CFGetTypeID(provided) != CGColorConversionInfoGetTypeID()) error = kvImageInvalidParameter;
            else converter->transform = provided ? (CGColorConversionInfoRef)CFRetain(provided) :
                mine_cgcolor_create_conversion(src, dst, output->renderingIntent);
            if (!error && !mine_cgcolor_transform_components(converter->transform, converter->input.channels, NULL,
                                                              converter->output.channels, NULL, 0)) error = kvImageUnsupportedConversion;
            if (!error) converter->identity = !provided && src == dst && !memcmp(&converter->input, &converter->output, sizeof(PixelFormat));
            if (!error && background) memcpy(converter->background, background, converter->output.channels * sizeof(CGFloat));
        }
    }
    CGColorSpaceRelease(fallback);
    if (result) *result = error;
    if (error) { [converter release]; return NULL; }
    return (vImageConverterRef)converter;
}
vImageConverterRef vImageConverter_CreateWithCGImageFormat(const vImage_CGImageFormat *src, const vImage_CGImageFormat *dst,
                                                          const CGFloat *background, vImage_Flags flags, vImage_Error *result) {
    return createConverter(NULL, src, dst, background, flags, result);
}
vImageConverterRef vImageConverter_CreateWithCGColorConversionInfo(CGColorConversionInfoRef transform, const vImage_CGImageFormat *src,
    const vImage_CGImageFormat *dst, const CGFloat *background, vImage_Flags flags, vImage_Error *result) {
    if (!transform) { if (result) *result = kvImageNullPointerArgument; return NULL; }
    return createConverter(transform, src, dst, background, flags, result);
}
static BOOL cvCGFormat(vImageCVImageFormatRef source,CGColorRenderingIntent intent,vImage_CGImageFormat *out) {
    if (![(id)source isKindOfClass:MineVImageCVFormat.class]) return NO;
    MineVImageCVFormat *format = (MineVImageCVFormat *)source;
    CGBitmapInfo first = format->opaque ? kCGImageAlphaNoneSkipFirst : kCGImageAlphaPremultipliedFirst;
    CGBitmapInfo last = format->opaque ? kCGImageAlphaNoneSkipLast : kCGImageAlphaPremultipliedLast;
    vImage_CGImageFormat output = {.bitsPerComponent = 8, .bitsPerPixel = 32, .colorSpace = format->colorSpace,
                                  .renderingIntent = intent};
    switch (format->pixelFormat) {
    case 'BGRA': output.bitmapInfo = first | kCGBitmapByteOrder32Little; break;
    case 32: output.bitmapInfo = first; break;
    case 'RGBA': output.bitmapInfo = last; break;
    case 'RGhA':
        output.bitsPerComponent = 16;
        output.bitsPerPixel = 64;
        output.bitmapInfo = last | kCGBitmapFloatComponents | kCGBitmapByteOrder16Little;
        break;
    case 'RGfA':
        output.bitsPerComponent = 32;
        output.bitsPerPixel = 128;
        output.bitmapInfo = last | kCGBitmapFloatComponents | kCGBitmapByteOrder32Little;
        break;
    default:
        return NO;
    }
    *out=output; return YES;
}
vImageConverterRef vImageConverter_CreateForCGToCVImageFormat(const vImage_CGImageFormat *src,vImageCVImageFormatRef dest,
    const CGFloat *background,vImage_Flags flags,vImage_Error *result) {
    vImage_CGImageFormat output;
    if (!src || !dest || !cvCGFormat(dest,src->renderingIntent,&output)) {
        if (result) *result=(!src || !dest)?kvImageNullPointerArgument:kvImageUnsupportedConversion;
        return NULL;
    }
    return createConverter(NULL,src,&output,background,flags,result);
}
vImageConverterRef vImageConverter_CreateForCVToCGImageFormat(vImageCVImageFormatRef src,const vImage_CGImageFormat *dest,
    const CGFloat *background,vImage_Flags flags,vImage_Error *result) {
    vImage_CGImageFormat input;
    if (!src || !dest || !cvCGFormat(src,dest->renderingIntent,&input)) {
        if (result) *result=(!src || !dest)?kvImageNullPointerArgument:kvImageUnsupportedConversion;
        return NULL;
    }
    return createConverter(NULL,&input,dest,background,flags,result);
}
void vImageConverter_Retain(vImageConverterRef value) { [(id)value retain]; }
void vImageConverter_Release(vImageConverterRef value) { [(id)value release]; }

static size_t byteOffset(const PixelFormat *f, unsigned index) {
    return (f->reversed ? f->components - index - 1 : index) * f->bytes;
}
static double loadComponent(const PixelFormat *f, const uint8_t *p, unsigned index) {
    p += byteOffset(f, index);
    if (f->bytes == 1) return *p / 255.0;
    if (f->bytes == 2) {
        uint16_t bits; memcpy(&bits, p, 2);
        if (f->bigEndian) bits = __builtin_bswap16(bits);
        return f->floating ? mine_half_to_float(bits) : bits / 65535.0;
    }
    uint32_t bits; float value;
    memcpy(&bits, p, 4);
    if (f->bigEndian) bits = __builtin_bswap32(bits);
    memcpy(&value, &bits, 4);
    return value;
}
static void storeComponent(const PixelFormat *f, uint8_t *p, unsigned index, double value) {
    p += byteOffset(f, index);
    if (!f->floating) value = fmin(1, fmax(0, value));
    if (f->bytes == 1) { *p = (uint8_t)(value * 255 + 0.5); return; }
    if (f->bytes == 2) {
        uint16_t bits = f->floating ? mine_float_to_half((float)value) : (uint16_t)(value * 65535 + 0.5);
        if (f->bigEndian) bits = __builtin_bswap16(bits);
        memcpy(p, &bits, 2);
    } else {
        float v = (float)value; uint32_t bits;
        memcpy(&bits, &v, 4);
        if (f->bigEndian) bits = __builtin_bswap32(bits);
        memcpy(p, &bits, 4);
    }
}
static void unpack(const PixelFormat *f, const uint8_t *pixel, double *components, double *alpha) {
    *alpha = f->hasAlpha ? loadComponent(f, pixel, f->alphaIndex) : 1;
    for (unsigned c = 0; c < f->channels; c++) {
        double value = loadComponent(f, pixel, c + f->colorIndex);
        if (f->premultiplied) value = *alpha == 0 ? 0 : value / *alpha;
        components[c] = f->decode[c*2] + value * (f->decode[c*2+1] - f->decode[c*2]);
    }
}
static void pack(const PixelFormat *f, uint8_t *pixel, const double *components, double alpha, const double *background) {
    for (unsigned c = 0; c < f->channels; c++) {
        double value = components[c];
        if (!f->hasAlpha) value = value * alpha + background[c] * (1 - alpha);
        double span = f->decode[c*2+1] - f->decode[c*2];
        value = span ? (value - f->decode[c*2]) / span : 0;
        if (f->premultiplied) value *= alpha;
        storeComponent(f, pixel, f->colorIndex + c, value);
    }
    if (f->components > f->channels) storeComponent(f, pixel, f->alphaIndex, f->hasAlpha ? alpha : 1);
}

vImage_Error vImageConvert_AnyToAny(vImageConverterRef ref, const vImage_Buffer *src, const vImage_Buffer *dst,
                                   void *tempBuffer, vImage_Flags flags) {
    (void)tempBuffer;
    if (!ref || !src || !dst) return kvImageNullPointerArgument;
    if (flags & ~(kvImageGetTempBufferSize | kvImageDoNotTile | kvImagePrintDiagnosticsToConsole)) return kvImageUnknownFlagsBit;
    if (src->width < dst->width || src->height < dst->height) return kvImageBufferSizeMismatch;
    MineVImageConverter *converter = (MineVImageConverter *)ref;
    PixelFormat *in = &converter->input, *out = &converter->output;
    size_t inputStep = in->components * in->bytes, outputStep = out->components * out->bytes;
    bool query = (flags & kvImageGetTempBufferSize) != 0;
    vImage_Error error = checkBuffer(src, inputStep, !query);
    if (error) return error;
    error = checkBuffer(dst, outputStep, !query);
    if (error) return error;
    if (src->rowBytes % in->alignment || dst->rowBytes % out->alignment) return kvImageInvalidImageFormat;
    if (query || !dst->width || !dst->height) return kvImageNoError;
    if (overlaps(src, dst) && (src->data != dst->data || src->rowBytes < dst->rowBytes || inputStep < outputStep))
        return kvImageOutOfPlaceOperationRequired;
    enum { chunk = 64 };
    double source[chunk * 3], destination[chunk * 3], alpha[chunk];
    for (size_t y = 0; y < dst->height; y++) {
        const uint8_t *input = (const uint8_t *)src->data + y * src->rowBytes;
        uint8_t *output = (uint8_t *)dst->data + y * dst->rowBytes;
        if (converter->identity) {
            memmove(output, input, dst->width * inputStep);
            continue;
        }
        for (size_t x = 0; x < dst->width;) {
            size_t n = dst->width - x;
            if (n > chunk) n = chunk;
            for (size_t i = 0; i < n; i++, input += inputStep)
                unpack(in, input, source + i * in->channels, alpha + i);
            if (!mine_cgcolor_transform_components(converter->transform, in->channels, source, out->channels, destination, n))
                return kvImageUnsupportedConversion;
            for (size_t i = 0; i < n; i++, output += outputStep)
                pack(out, output, destination + i * out->channels, alpha[i], converter->background);
            x += n;
        }
    }
    return kvImageNoError;
}

vImage_Error vImageBuffer_InitWithCGImage(vImage_Buffer *buf, vImage_CGImageFormat *format, const CGFloat *background,
                                         CGImageRef image, vImage_Flags flags) {
    if (!buf) return kvImageNullPointerArgument;
    if (!(flags & kvImageNoAllocate)) buf->data = NULL;
    if (!format || !image) return kvImageNullPointerArgument;
    if (flags & ~(kvImageNoAllocate | kvImageDoNotTile | kvImagePrintDiagnosticsToConsole | kvImageHDRContent))
        return kvImageUnknownFlagsBit;
    size_t width = CGImageGetWidth(image), height = CGImageGetHeight(image);
    if (!width || !height) return kvImageInvalidImageObject;
    vImage_CGImageFormat native = {
        .bitsPerComponent = CGImageGetBitsPerComponent(image), .bitsPerPixel = CGImageGetBitsPerPixel(image),
        .colorSpace = CGImageGetColorSpace(image), .bitmapInfo = CGImageGetBitmapInfo(image),
        .decode = CGImageGetDecode(image), .renderingIntent = CGImageGetRenderingIntent(image)
    };
    size_t length;
    const void *pixels = mine_cg_data_provider_bytes(CGImageGetDataProvider(image), &length);
    size_t stride = CGImageGetBytesPerRow(image);
    if (!pixels || !stride || height > length / stride) return kvImageInvalidImageObject;
    vImage_Buffer src = {(void *)pixels, height, width, stride};
    vImage_Error error;
    vImageConverterRef converter = vImageConverter_CreateWithCGImageFormat(&native, format, background,
        flags & (kvImageDoNotTile | kvImagePrintDiagnosticsToConsole | kvImageHDRContent), &error);
    if (!converter) return error;
    vImage_Buffer out = {.width=width, .height=height};
    if (flags & kvImageNoAllocate) {
        out.data = buf->data; out.rowBytes = buf->rowBytes;
    } else {
        size_t step = format->bitsPerPixel / 8;
        if (!step || width > (SIZE_MAX-15) / step) error = kvImageInvalidRowBytes;
        else {
            out.rowBytes = (width * step + 15) & ~(size_t)15;
            if (height > SIZE_MAX / out.rowBytes) error = kvImageMemoryAllocationError;
            else if (!(out.data = malloc(height * out.rowBytes))) error = kvImageMemoryAllocationError;
        }
    }
    if (!error) error = vImageConvert_AnyToAny(converter, &src, &out, NULL, flags & (kvImageDoNotTile | kvImagePrintDiagnosticsToConsole));
    vImageConverter_Release(converter);
    if (error) {
        if (!(flags & kvImageNoAllocate)) free(out.data);
        return error;
    }
    *buf = out;
    return kvImageNoError;
}

static vImage_Error convertCV(vImage_Buffer *buffer,const vImage_CGImageFormat *format,CVPixelBufferRef pixel,
                              vImageCVImageFormatRef supplied,const CGFloat *background,vImage_Flags flags,BOOL write) {
    if (!buffer || !format || !pixel) return kvImageNullPointerArgument;
    if (flags & ~(kvImageNoAllocate|kvImageDoNotTile|kvImagePrintDiagnosticsToConsole)) return kvImageUnknownFlagsBit;
    if (CVPixelBufferIsPlanar(pixel)) return kvImageUnsupportedConversion;
    size_t width=CVPixelBufferGetWidth(pixel),height=CVPixelBufferGetHeight(pixel);
    if (write && (width!=buffer->width || height!=buffer->height)) return kvImageBufferSizeMismatch;
    vImageCVImageFormatRef cv=supplied ?: vImageCVImageFormat_CreateWithCVPixelBuffer(pixel);
    if (![(id)cv isKindOfClass:MineVImageCVFormat.class] ||
        ((MineVImageCVFormat *)cv)->pixelFormat!=CVPixelBufferGetPixelFormatType(pixel)) {
        if (!supplied) vImageCVImageFormat_Release(cv);
        return kvImageInvalidImageFormat;
    }
    vImage_Error error=0;
    vImageConverterRef converter=write ? vImageConverter_CreateForCGToCVImageFormat(format,cv,background,flags&~kvImageNoAllocate,&error)
                                      : vImageConverter_CreateForCVToCGImageFormat(cv,format,background,flags&~kvImageNoAllocate,&error);
    if (!supplied) vImageCVImageFormat_Release(cv);
    if (!converter) return error;
    vImage_Buffer image=*buffer;
    BOOL allocate=!write && !(flags&kvImageNoAllocate);
    if (allocate) error=vImageBuffer_Init(&image,height,width,format->bitsPerPixel,kvImageNoFlags);
    else { image.width=width; image.height=height; }
    uint64_t lock=write?0:kCVPixelBufferLock_ReadOnly;
    if (!error) {
        if (CVPixelBufferLockBaseAddress(pixel,lock)) error=kvImageInvalidImageObject;
        else {
            vImage_Buffer surface={CVPixelBufferGetBaseAddress(pixel),height,width,CVPixelBufferGetBytesPerRow(pixel)};
            error=vImageConvert_AnyToAny(converter,write?&image:&surface,write?&surface:&image,NULL,flags&~kvImageNoAllocate);
            CVPixelBufferUnlockBaseAddress(pixel,lock);
        }
    }
    vImageConverter_Release(converter);
    if (!error && !write) *buffer=image;
    else if (error && allocate && image.data!=buffer->data) free(image.data);
    return error;
}
vImage_Error vImageBuffer_InitWithCVPixelBuffer(vImage_Buffer *buffer,vImage_CGImageFormat *format,CVPixelBufferRef pixel,
    vImageCVImageFormatRef cv,const CGFloat *background,vImage_Flags flags) {
    return convertCV(buffer,format,pixel,cv,background,flags,NO);
}
vImage_Error vImageBuffer_CopyToCVPixelBuffer(const vImage_Buffer *buffer,const vImage_CGImageFormat *format,CVPixelBufferRef pixel,
    vImageCVImageFormatRef cv,const CGFloat *background,vImage_Flags flags) {
    return convertCV((vImage_Buffer *)buffer,format,pixel,cv,background,flags,YES);
}
typedef struct { void (*callback)(void *,void *);void *user;BOOL owned; } ImageStorage;
static void disposeImage(void *context,const void *data,size_t size) {
    (void)size;
    ImageStorage *storage=context;
    if (storage->owned) {
        if (storage->callback) storage->callback(storage->user,(void *)data);
        else free((void *)data);
    }
    free(storage);
}
CGImageRef vImageCreateCGImageFromBuffer(const vImage_Buffer *buffer,const vImage_CGImageFormat *format,
    void (*callback)(void *,void *),void *user,vImage_Flags flags,vImage_Error *outError) {
    vImage_Error status=0;
    if (!buffer || !format) status=kvImageNullPointerArgument;
    else if (flags&~(kvImageNoAllocate|kvImageDoNotTile|kvImagePrintDiagnosticsToConsole)) status=kvImageUnknownFlagsBit;
    else if (!format->bitsPerPixel || !buffer->rowBytes || buffer->height>SIZE_MAX/buffer->rowBytes) status=kvImageInvalidImageFormat;
    else status=checkBuffer(buffer,(format->bitsPerPixel+7u)/8u,true);
    CGImageRef image=NULL;
    if (!status) {
        size_t bytes=buffer->height*buffer->rowBytes;
        CGDataProviderRef provider=NULL;
        ImageStorage *storage=NULL;
        if (flags&kvImageNoAllocate) {
            storage=calloc(1,sizeof(*storage));
            if (storage) {
                storage->callback=callback;storage->user=user;
                provider=CGDataProviderCreateWithData(storage,buffer->data,bytes,disposeImage);
                if (!provider) { free(storage);storage=NULL; }
            }
        } else {
            CFDataRef copy=CFDataCreate(NULL,buffer->data,bytes);
            if (copy) { provider=CGDataProviderCreateWithCFData(copy);CFRelease(copy); }
        }
        if (provider) {
            CGColorSpaceRef space=format->colorSpace ?: CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
            image=CGImageCreate(buffer->width,buffer->height,format->bitsPerComponent,format->bitsPerPixel,buffer->rowBytes,
                space,format->bitmapInfo,provider,format->decode,false,format->renderingIntent);
            if (!format->colorSpace) CGColorSpaceRelease(space);
            if (storage) storage->owned=image!=NULL;
            CGDataProviderRelease(provider);
            if (!image) status=kvImageInvalidImageFormat;
        } else status=kvImageMemoryAllocationError;
    }
    if (outError) *outError=status;
    return image;
}
