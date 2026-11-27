/* SPDX-License-Identifier: MIT */
#include <Accelerate/vImage.h>
#include <math.h>
#include <stdio.h>
#include <string.h>

typedef struct {
    vImageYpCbCrType format;
    vImage_YpCbCrPixelRange range;
    vImage_YpCbCrToARGBMatrix matrix;
} DecodeInfo;

typedef struct {
    vImageYpCbCrType format;
    vImage_YpCbCrPixelRange range;
    vImage_ARGBToYpCbCrMatrix matrix;
} EncodeInfo;

_Static_assert(sizeof(DecodeInfo) <= sizeof(vImage_YpCbCrToARGB), "vImage decode info ABI");
_Static_assert(sizeof(EncodeInfo) <= sizeof(vImage_ARGBToYpCbCr), "vImage encode info ABI");

static vImage_Error conversionResult(const char *operation, vImage_Error error, vImage_Flags flags)
{
    if (error < 0 && (flags & kvImagePrintDiagnosticsToConsole))
        fprintf(stderr, "%s: vImage error %ld\n", operation, error);
    return error;
}

static vImage_Error conversionParameters(const void *matrix, const vImage_YpCbCrPixelRange *range,
    const void *info, vImageYpCbCrType yuv, vImageARGBType rgb, vImage_Flags flags)
{
    if (!matrix || !range || !info) return kvImageNullPointerArgument;
    if (flags & ~(kvImageDoNotTile | kvImagePrintDiagnosticsToConsole)) return kvImageUnknownFlagsBit;
    if (rgb != kvImageARGB8888 || (yuv != kvImage420Yp8_Cb8_Cr8 && yuv != kvImage420Yp8_CbCr8 &&
        yuv != kvImage422CbYpCrYp8)) return kvImageUnsupportedConversion;
    if (range->Yp_bias < 0 || range->YpRangeMax > 255 || range->YpRangeMax <= range->Yp_bias ||
        range->CbCr_bias < 0 || range->CbCrRangeMax > 255 || range->CbCrRangeMax <= range->CbCr_bias ||
        range->YpMin < 0 || range->YpMax > 255 || range->YpMax < range->YpMin ||
        range->CbCrMin < 0 || range->CbCrMax > 255 || range->CbCrMax < range->CbCrMin)
        return kvImageInvalidParameter;
    return kvImageNoError;
}

vImage_Error vImageConvert_YpCbCrToARGB_GenerateConversion(const vImage_YpCbCrToARGBMatrix *matrix,
    const vImage_YpCbCrPixelRange *range, vImage_YpCbCrToARGB *info, vImageYpCbCrType yuv,
    vImageARGBType rgb, vImage_Flags flags)
{
    vImage_Error error = conversionParameters(matrix, range, info, yuv, rgb, flags);
    if (error) return conversionResult(__func__, error, flags);
    if (!isfinite(matrix->Yp) || !isfinite(matrix->Cr_R) || !isfinite(matrix->Cr_G) ||
        !isfinite(matrix->Cb_G) || !isfinite(matrix->Cb_B))
        return conversionResult(__func__, kvImageInvalidParameter, flags);
    DecodeInfo values = {yuv, *range, *matrix};
    values.matrix.Yp *= 255.f / (range->YpRangeMax - range->Yp_bias);
    float chroma = 127.5f / (range->CbCrRangeMax - range->CbCr_bias);
    values.matrix.Cr_R *= chroma;
    values.matrix.Cr_G *= chroma;
    values.matrix.Cb_G *= chroma;
    values.matrix.Cb_B *= chroma;
    if (!isfinite(values.matrix.Yp) || !isfinite(values.matrix.Cr_R) || !isfinite(values.matrix.Cr_G) ||
        !isfinite(values.matrix.Cb_G) || !isfinite(values.matrix.Cb_B))
        return conversionResult(__func__, kvImageInvalidParameter, flags);
    memset(info, 0, sizeof(*info));
    memcpy(info->opaque, &values, sizeof(values));
    return kvImageNoError;
}

vImage_Error vImageConvert_ARGBToYpCbCr_GenerateConversion(const vImage_ARGBToYpCbCrMatrix *matrix,
    const vImage_YpCbCrPixelRange *range, vImage_ARGBToYpCbCr *info, vImageARGBType rgb,
    vImageYpCbCrType yuv, vImage_Flags flags)
{
    vImage_Error error = conversionParameters(matrix, range, info, yuv, rgb, flags);
    if (error) return conversionResult(__func__, error, flags);
    if (!isfinite(matrix->R_Yp) || !isfinite(matrix->G_Yp) || !isfinite(matrix->B_Yp) ||
        !isfinite(matrix->R_Cb) || !isfinite(matrix->G_Cb) || !isfinite(matrix->B_Cb_R_Cr) ||
        !isfinite(matrix->G_Cr) || !isfinite(matrix->B_Cr))
        return conversionResult(__func__, kvImageInvalidParameter, flags);
    EncodeInfo values = {yuv, *range, *matrix};
    float luma = (range->YpRangeMax - range->Yp_bias) / 255.f;
    float chroma = (range->CbCrRangeMax - range->CbCr_bias) / 127.5f;
    values.matrix.R_Yp *= luma;
    values.matrix.G_Yp *= luma;
    values.matrix.B_Yp *= luma;
    values.matrix.R_Cb *= chroma;
    values.matrix.G_Cb *= chroma;
    values.matrix.B_Cb_R_Cr *= chroma;
    values.matrix.G_Cr *= chroma;
    values.matrix.B_Cr *= chroma;
    memset(info, 0, sizeof(*info));
    memcpy(info->opaque, &values, sizeof(values));
    return kvImageNoError;
}

static vImage_Error checkBuffer(const vImage_Buffer *buffer, size_t width, size_t height, size_t rowSize)
{
    if (!buffer || !buffer->data) return kvImageNullPointerArgument;
    if (width > buffer->width || height > buffer->height) return kvImageRoiLargerThanInputBuffer;
    if (rowSize > buffer->rowBytes || (height > 1 && buffer->rowBytes > (SIZE_MAX - rowSize) / (height - 1)))
        return kvImageInvalidRowBytes;
    return kvImageNoError;
}

static const uint8_t identity[4] = {0, 1, 2, 3};

static vImage_Error checkMap(const uint8_t map[4], int unique)
{
    unsigned mask = 0;
    for (unsigned i = 0; i < 4; ++i) {
        if (map[i] > 3 || (unique && (mask & (1u << map[i])))) return kvImageInvalidParameter;
        mask |= 1u << map[i];
    }
    return kvImageNoError;
}

static size_t halfSize(size_t n) { return n / 2 + n % 2; }

static int clamp(int value, int low, int high)
{
    return value < low ? low : (value > high ? high : value);
}

static uint8_t roundByte(float value, int low, int high)
{
    if (!(value > low)) return (uint8_t)low;
    if (value >= high) return (uint8_t)high;
    return (uint8_t)(unsigned)(value + 0.5f);
}

static const uint8_t *readRow(const vImage_Buffer *buffer, size_t row)
{
    return (const uint8_t *)buffer->data + row * buffer->rowBytes;
}

static uint8_t *writeRow(const vImage_Buffer *buffer, size_t row)
{
    return (uint8_t *)buffer->data + row * buffer->rowBytes;
}

static void decodePair(const DecodeInfo *info, const uint8_t map[4], uint8_t alpha,
    int y0, int y1, int cb, int cr, uint8_t *dest, size_t count)
{
    const vImage_YpCbCrToARGBMatrix *m = &info->matrix;
    const vImage_YpCbCrPixelRange *r = &info->range;
    cb = clamp(cb, r->CbCrMin, r->CbCrMax) - r->CbCr_bias;
    cr = clamp(cr, r->CbCrMin, r->CbCrMax) - r->CbCr_bias;
    float red = m->Cr_R * cr;
    float green = m->Cb_G * cb + m->Cr_G * cr;
    float blue = m->Cb_B * cb;
    const int luma[] = {y0, y1};
    for (size_t i = 0; i < count; ++i, dest += 4) {
        float y = m->Yp * (clamp(luma[i], r->YpMin, r->YpMax) - r->Yp_bias);
        uint8_t argb[4] = {alpha, roundByte(y + red, 0, 255), roundByte(y + green, 0, 255),
                           roundByte(y + blue, 0, 255)};
        for (unsigned c = 0; c < 4; ++c) dest[c] = argb[map[c]];
    }
}

static vImage_Error decode(const vImage_Buffer *y, const vImage_Buffer *cb, const vImage_Buffer *cr,
    const vImage_Buffer *dest, const vImage_YpCbCrToARGB *data, vImageYpCbCrType format,
    const uint8_t *map, uint8_t alpha, vImage_Flags flags)
{
    if (flags & ~(kvImageDoNotTile | kvImageGetTempBufferSize | kvImagePrintDiagnosticsToConsole))
        return kvImageUnknownFlagsBit;
    if (flags & kvImageGetTempBufferSize) return kvImageNoError;
    if (!dest || !data) return kvImageNullPointerArgument;
    DecodeInfo info;
    memcpy(&info, data->opaque, sizeof(info));
    if (info.format != format) return kvImageInvalidParameter;
    if (!map) map = identity;
    vImage_Error error = checkMap(map, 0);
    if (error) return error;
    size_t w = dest->width, h = dest->height;
    if (w > SIZE_MAX / 4) return kvImageInvalidRowBytes;
    size_t cw = halfSize(w), ch = halfSize(h);
    error = checkBuffer(dest, w, h, 4 * w);
    if (error) return error;
    if (format == kvImage422CbYpCrYp8) {
        error = checkBuffer(y, w, h, 4 * cw);
    } else {
        error = checkBuffer(y, w, h, w);
        if (!error) error = checkBuffer(cb, cw, ch, format == kvImage420Yp8_CbCr8 ? 2 * cw : cw);
        if (!error && format == kvImage420Yp8_Cb8_Cr8) error = checkBuffer(cr, cw, ch, cw);
    }
    if (error || !w || !h) return error;

    for (size_t row = 0; row < h; ++row) {
        const uint8_t *luma = readRow(y, row);
        uint8_t *rgb = writeRow(dest, row);
        if (format == kvImage422CbYpCrYp8) {
            for (size_t x = 0; x < w; x += 2) {
                const uint8_t *pair = luma + 2 * x;
                decodePair(&info, map, alpha, pair[1], pair[3], pair[0], pair[2], rgb + 4 * x, w - x > 1 ? 2 : 1);
            }
            continue;
        }
        const uint8_t *blue = readRow(cb, row / 2);
        const uint8_t *red = cr ? readRow(cr, row / 2) : blue + 1;
        size_t stride = cr ? 1 : 2;
        for (size_t x = 0; x < w; x += 2) {
            size_t count = w - x > 1 ? 2 : 1;
            size_t uv = (x / 2) * stride;
            decodePair(&info, map, alpha, luma[x], luma[x + count - 1], blue[uv], red[uv], rgb + x * 4, count);
        }
    }
    return kvImageNoError;
}

static uint8_t encodeLuma(const EncodeInfo *info, int red, int green, int blue)
{
    const vImage_ARGBToYpCbCrMatrix *m = &info->matrix;
    const vImage_YpCbCrPixelRange *r = &info->range;
    return roundByte(r->Yp_bias + m->R_Yp * red + m->G_Yp * green + m->B_Yp * blue, r->YpMin, r->YpMax);
}

static void encodeChroma(const EncodeInfo *info, float red, float green, float blue, uint8_t *cb, uint8_t *cr)
{
    const vImage_ARGBToYpCbCrMatrix *m = &info->matrix;
    const vImage_YpCbCrPixelRange *r = &info->range;
    *cb = roundByte(r->CbCr_bias + m->R_Cb * red + m->G_Cb * green + m->B_Cb_R_Cr * blue, r->CbCrMin, r->CbCrMax);
    *cr = roundByte(r->CbCr_bias + m->B_Cb_R_Cr * red + m->G_Cr * green + m->B_Cr * blue, r->CbCrMin, r->CbCrMax);
}

static vImage_Error encode(const vImage_Buffer *src, const vImage_Buffer *y, const vImage_Buffer *cb,
    const vImage_Buffer *cr, const vImage_ARGBToYpCbCr *data, vImageYpCbCrType format,
    const uint8_t *map, vImage_Flags flags)
{
    if (flags & ~(kvImageDoNotTile | kvImageGetTempBufferSize | kvImagePrintDiagnosticsToConsole))
        return kvImageUnknownFlagsBit;
    if (flags & kvImageGetTempBufferSize) return kvImageNoError;
    if (!y || !data) return kvImageNullPointerArgument;
    EncodeInfo info;
    memcpy(&info, data->opaque, sizeof(info));
    if (info.format != format) return kvImageInvalidParameter;
    if (!map) map = identity;
    vImage_Error error = checkMap(map, 1);
    if (error) return error;
    size_t w = y->width, h = y->height;
    if (w > SIZE_MAX / 4) return kvImageInvalidRowBytes;
    size_t cw = halfSize(w), ch = halfSize(h);
    int packed = format == kvImage422CbYpCrYp8;
    error = checkBuffer(src, w, h, 4 * w);
    if (!error) error = checkBuffer(y, w, h, packed ? 4 * cw : w);
    if (!error && !packed) error = checkBuffer(cb, cw, ch, cr ? cw : 2 * cw);
    if (!error && format == kvImage420Yp8_Cb8_Cr8) error = checkBuffer(cr, cw, ch, cw);
    if (error || !w || !h) return error;

    for (size_t row = 0; row < h; row += packed ? 1 : 2) {
        size_t rows = !packed && h - row > 1 ? 2 : 1;
        uint8_t *topY = writeRow(y, row);
        uint8_t *bottomY = rows == 2 ? writeRow(y, row + 1) : topY;
        const uint8_t *topRGB = readRow(src, row);
        const uint8_t *bottomRGB = rows == 2 ? readRow(src, row + 1) : topRGB;
        uint8_t *cbOut = packed ? topY : writeRow(cb, row / 2);
        uint8_t *crOut = packed ? topY + 2 : (cr ? writeRow(cr, row / 2) : cbOut + 1);
        size_t stride = packed ? 4 : (cr ? 1 : 2);
        for (size_t x = 0; x < w; x += 2) {
            size_t columns = w - x > 1 ? 2 : 1;
            unsigned red = 0, green = 0, blue = 0;
            for (size_t dy = 0; dy < rows; ++dy) {
                const uint8_t *pixels = dy ? bottomRGB : topRGB;
                uint8_t *luma = dy ? bottomY : topY;
                for (size_t dx = 0; dx < columns; ++dx) {
                    const uint8_t *pixel = pixels + 4 * (x + dx);
                    int r = pixel[map[1]], g = pixel[map[2]], b = pixel[map[3]];
                    uint8_t yp = encodeLuma(&info, r, g, b);
                    luma[packed ? 2 * (x + dx) + 1 : x + dx] = yp;
                    if (packed && columns == 1) luma[2 * x + 3] = yp;
                    red += r;
                    green += g;
                    blue += b;
                }
            }
            float scale = 1.f / (float)(columns * rows);
            size_t uv = (x / 2) * stride;
            encodeChroma(&info, red * scale, green * scale, blue * scale, cbOut + uv, crOut + uv);
        }
    }
    return kvImageNoError;
}

vImage_Error vImageConvert_420Yp8_Cb8_Cr8ToARGB8888(const vImage_Buffer *y, const vImage_Buffer *cb,
    const vImage_Buffer *cr, const vImage_Buffer *dest, const vImage_YpCbCrToARGB *info,
    const uint8_t map[4], uint8_t alpha, vImage_Flags flags)
{
    return conversionResult(__func__, decode(y, cb, cr, dest, info, kvImage420Yp8_Cb8_Cr8, map, alpha, flags), flags);
}

vImage_Error vImageConvert_420Yp8_CbCr8ToARGB8888(const vImage_Buffer *y, const vImage_Buffer *uv,
    const vImage_Buffer *dest, const vImage_YpCbCrToARGB *info, const uint8_t map[4], uint8_t alpha, vImage_Flags flags)
{
    return conversionResult(__func__, decode(y, uv, NULL, dest, info, kvImage420Yp8_CbCr8, map, alpha, flags), flags);
}

vImage_Error vImageConvert_422CbYpCrYp8ToARGB8888(const vImage_Buffer *src, const vImage_Buffer *dest,
    const vImage_YpCbCrToARGB *info, const uint8_t map[4], uint8_t alpha, vImage_Flags flags)
{
    return conversionResult(__func__, decode(src, NULL, NULL, dest, info, kvImage422CbYpCrYp8, map, alpha, flags), flags);
}

vImage_Error vImageConvert_ARGB8888To420Yp8_Cb8_Cr8(const vImage_Buffer *src, const vImage_Buffer *y,
    const vImage_Buffer *cb, const vImage_Buffer *cr, const vImage_ARGBToYpCbCr *info,
    const uint8_t map[4], vImage_Flags flags)
{
    return conversionResult(__func__, encode(src, y, cb, cr, info, kvImage420Yp8_Cb8_Cr8, map, flags), flags);
}

vImage_Error vImageConvert_ARGB8888To420Yp8_CbCr8(const vImage_Buffer *src, const vImage_Buffer *y,
    const vImage_Buffer *uv, const vImage_ARGBToYpCbCr *info, const uint8_t map[4], vImage_Flags flags)
{
    return conversionResult(__func__, encode(src, y, uv, NULL, info, kvImage420Yp8_CbCr8, map, flags), flags);
}

vImage_Error vImageConvert_ARGB8888To422CbYpCrYp8(const vImage_Buffer *src, const vImage_Buffer *dest,
    const vImage_ARGBToYpCbCr *info, const uint8_t map[4], vImage_Flags flags)
{
    return conversionResult(__func__, encode(src, dest, NULL, NULL, info, kvImage422CbYpCrYp8, map, flags), flags);
}
