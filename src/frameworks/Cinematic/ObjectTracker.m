/* SPDX-License-Identifier: MIT */
#import "CinematicInternal.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
    const uint8_t *bytes;
    size_t width, height, stride, element;
} LumaImage;

static BOOL mapLuma(CVPixelBufferRef pixel, LumaImage *image) {
    if (!pixel) return NO;
    OSType format = CVPixelBufferGetPixelFormatType(pixel);
    BOOL planar = format == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange ||
                  format == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange ||
                  format == kCVPixelFormatType_420YpCbCr8Planar;
    if ((!planar && format != kCVPixelFormatType_32BGRA) || CVPixelBufferLockBaseAddress(pixel, kCVPixelBufferLock_ReadOnly))
        return NO;
    image->width = CVPixelBufferGetWidth(pixel);
    image->height = CVPixelBufferGetHeight(pixel);
    image->stride = planar ? CVPixelBufferGetBytesPerRowOfPlane(pixel, 0) : CVPixelBufferGetBytesPerRow(pixel);
    image->bytes = planar ? CVPixelBufferGetBaseAddressOfPlane(pixel, 0) : CVPixelBufferGetBaseAddress(pixel);
    image->element = planar ? 1 : 4;
    if (image->width && image->height && image->bytes && image->stride / image->element >= image->width) return YES;
    CVPixelBufferUnlockBaseAddress(pixel, kCVPixelBufferLock_ReadOnly);
    return NO;
}

static unsigned luma(const LumaImage *image, size_t x, size_t y) {
    const uint8_t *p = image->bytes + y * image->stride + x * image->element;
    return image->element == 1 ? p[0] : (19u * p[0] + 183u * p[1] + 54u * p[2]) >> 8;
}

static BOOL normalizedRect(CGRect rect) {
    return isfinite(rect.origin.x) && isfinite(rect.origin.y) && rect.origin.x >= 0 && rect.origin.y >= 0 &&
           rect.size.width > 0 && rect.size.height > 0 && rect.origin.x + rect.size.width <= 1 &&
           rect.origin.y + rect.size.height <= 1;
}

enum { PatchWidth = 12, PatchSamples = PatchWidth * PatchWidth, SearchSteps = 12, RegionWidth = 48 };

static float samplePatch(const LumaImage *image, CGRect rect, float patch[PatchSamples]) {
    unsigned sum = 0;
    for (unsigned y = 0; y < PatchWidth; ++y) {
        size_t py = fmin(image->height - 1, (rect.origin.y + (y + 0.5) * rect.size.height / PatchWidth) * image->height);
        for (unsigned x = 0; x < PatchWidth; ++x) {
            size_t px = fmin(image->width - 1, (rect.origin.x + (x + 0.5) * rect.size.width / PatchWidth) * image->width);
            unsigned sample = luma(image, px, py);
            patch[y * PatchWidth + x] = (float)sample;
            sum += sample;
        }
    }
    float mean = (float)sum / PatchSamples, energy = 0;
    for (unsigned i = 0; i < PatchSamples; ++i) {
        patch[i] -= mean;
        energy += patch[i] * patch[i];
    }
    if (energy < 16 * PatchSamples) return 0;
    float inverse = 1 / sqrtf(energy);
    for (unsigned i = 0; i < PatchSamples; ++i) patch[i] *= inverse;
    return energy;
}

static CNBoundsPrediction *prediction(CGRect rect, float confidence) {
    CNBoundsPrediction *result = [[[CNBoundsPrediction alloc] init] autorelease];
    result.normalizedBounds = rect;
    result.confidence = confidence;
    return result;
}

static CNBoundsPrediction *seededRegion(const LumaImage *image, CGPoint point) {
    const CGFloat span = 0.48;
    CGFloat left = fmax(0, fmin(1 - span, point.x - span / 2));
    CGFloat top = fmax(0, fmin(1 - span, point.y - span / 2));
    const CGFloat step = span / RegionWidth;
    int sx = fmin(RegionWidth - 1, (point.x - left) / step), sy = fmin(RegionWidth - 1, (point.y - top) / step);
    unsigned seed = luma(image, fmin(image->width - 1, point.x * image->width),
                               fmin(image->height - 1, point.y * image->height));
    BOOL visited[RegionWidth * RegionWidth] = {0};
    uint16_t queue[RegionWidth * RegionWidth];
    unsigned read = 0, count = 1;
    queue[0] = sy * RegionWidth + sx;
    visited[queue[0]] = YES;
    int xmin = sx, xmax = sx, ymin = sy, ymax = sy;
    BOOL touchesEdge = NO;
    const int directions[][2] = {{-1,0},{1,0},{0,-1},{0,1}};
    while (read < count) {
        int cell = queue[read++], x = cell % RegionWidth, y = cell / RegionWidth;
        if (x < xmin) xmin = x;
        if (x > xmax) xmax = x;
        if (y < ymin) ymin = y;
        if (y > ymax) ymax = y;
        if (!x || !y || x == RegionWidth - 1 || y == RegionWidth - 1) touchesEdge = YES;
        for (unsigned direction = 0; direction < 4; ++direction) {
            int nx = x + directions[direction][0], ny = y + directions[direction][1];
            if (nx < 0 || ny < 0 || nx >= RegionWidth || ny >= RegionWidth) continue;
            int next = ny * RegionWidth + nx;
            if (visited[next]) continue;
            visited[next] = YES;
            size_t px = fmin(image->width - 1, (left + (nx + 0.5) * step) * image->width);
            size_t py = fmin(image->height - 1, (top + (ny + 0.5) * step) * image->height);
            if (abs((int)luma(image, px, py) - (int)seed) <= 26) queue[count++] = next;
        }
    }
    if (touchesEdge || count < 4) return nil;
    CGFloat x0 = fmax(0, left + (xmin - 1) * step), y0 = fmax(0, top + (ymin - 1) * step);
    CGFloat x1 = fmin(1, left + (xmax + 2) * step), y1 = fmin(1, top + (ymax + 2) * step);
    float coverage = (float)count / ((xmax - xmin + 1) * (ymax - ymin + 1));
    return prediction(CGRectMake(x0, y0, x1 - x0, y1 - y0), coverage);
}

@implementation CNBoundsPrediction
@end

@implementation CNObjectTracker {
    NSMutableArray<CNDetection *> *_detections;
    float _template[PatchSamples];
    CGRect _bounds;
}
+ (BOOL)isSupported { return YES; }
- (instancetype)initWithCommandQueue:(id<MTLCommandQueue>)queue {
    (void)queue;
    if ((self = [super init])) _detections = [NSMutableArray new];
    return self;
}
- (void)dealloc { [_detections release]; [super dealloc]; }
- (CNBoundsPrediction *)findObjectAtPoint:(CGPoint)point sourceImage:(CVPixelBufferRef)image {
    if (!isfinite(point.x) || !isfinite(point.y) || point.x < 0 || point.x > 1 || point.y < 0 || point.y > 1) return nil;
    LumaImage lumaImage;
    if (!mapLuma(image, &lumaImage)) return nil;
    CNBoundsPrediction *result = seededRegion(&lumaImage, point);
    CVPixelBufferUnlockBaseAddress(image, kCVPixelBufferLock_ReadOnly);
    return result;
}
- (BOOL)startTrackingAt:(CMTime)time within:(CGRect)rect sourceImage:(CVPixelBufferRef)image
        sourceDisparity:(CVPixelBufferRef)disparity {
    if (!CNFiniteTime(time) || !normalizedRect(rect)) return NO;
    @synchronized(self) {
        LumaImage lumaImage;
        if (!mapLuma(image, &lumaImage)) return NO;
        float patch[PatchSamples];
        float contrast = samplePatch(&lumaImage, rect, patch);
        CVPixelBufferUnlockBaseAddress(image, kCVPixelBufferLock_ReadOnly);
        if (!contrast) return NO;
        float depth = [CNDetection disparityInNormalizedRect:rect sourceDisparity:disparity
                                              detectionType:CNDetectionTypeCustom priorDisparity:NAN];
        if (!isfinite(depth)) return NO;
        CNDetection *detection = [[[CNDetection alloc] initWithTime:time detectionType:CNDetectionTypeCustom
                                                   normalizedRect:rect focusDisparity:depth] autorelease];
        [_detections removeAllObjects];
        [_detections addObject:detection];
        memcpy(_template, patch, sizeof(_template));
        _bounds = rect;
        return YES;
    }
}
- (CNBoundsPrediction *)continueTrackingAt:(CMTime)time sourceImage:(CVPixelBufferRef)image
                           sourceDisparity:(CVPixelBufferRef)disparity {
    if (!CNFiniteTime(time)) return nil;
    @synchronized(self) {
        CNDetection *prior = _detections.lastObject;
        if (!prior || CMTimeCompare(time, prior.time) <= 0) return nil;
        LumaImage lumaImage;
        if (!mapLuma(image, &lumaImage)) return nil;
        CGFloat dx = fmax(1.0 / lumaImage.width, fmin(0.012, _bounds.size.width / 16));
        CGFloat dy = fmax(1.0 / lumaImage.height, fmin(0.012, _bounds.size.height / 16));
        CGRect best = _bounds;
        float bestScore = -1, patch[PatchSamples], bestPatch[PatchSamples];
        for (int y = -SearchSteps; y <= SearchSteps; ++y) {
            for (int x = -SearchSteps; x <= SearchSteps; ++x) {
                CGRect candidate = CGRectMake(_bounds.origin.x + x * dx, _bounds.origin.y + y * dy,
                                              _bounds.size.width, _bounds.size.height);
                if (!normalizedRect(candidate) || !samplePatch(&lumaImage, candidate, patch)) continue;
                float score = 0;
                for (unsigned i = 0; i < PatchSamples; ++i) score += _template[i] * patch[i];
                score -= 0.0003f * (x * x + y * y);
                if (score <= bestScore) continue;
                bestScore = score;
                best = candidate;
                memcpy(bestPatch, patch, sizeof(bestPatch));
            }
        }
        CVPixelBufferUnlockBaseAddress(image, kCVPixelBufferLock_ReadOnly);
        if (bestScore < 0.52) return nil;
        float depth = [CNDetection disparityInNormalizedRect:best sourceDisparity:disparity
                                              detectionType:CNDetectionTypeCustom priorDisparity:prior.focusDisparity];
        if (!isfinite(depth)) return nil;
        CNDetection *detection = [[[CNDetection alloc] initWithTime:time detectionType:CNDetectionTypeCustom
                                                   normalizedRect:best focusDisparity:depth] autorelease];
        [_detections addObject:detection];
        _bounds = best;
        float norm = 0;
        for (unsigned i = 0; i < PatchSamples; ++i) {
            _template[i] = _template[i] * 0.8f + bestPatch[i] * 0.2f;
            norm += _template[i] * _template[i];
        }
        norm = 1 / sqrtf(norm);
        for (unsigned i = 0; i < PatchSamples; ++i) _template[i] *= norm;
        return prediction(best, fminf(bestScore, 1));
    }
}
- (CNDetectionTrack *)finishDetectionTrack {
    @synchronized(self) {
        CNDetectionTrack *result = [[[CNCustomDetectionTrack alloc] initWithDetections:_detections smooth:YES] autorelease];
        if (result) [_detections removeAllObjects];
        return result;
    }
}
- (void)resetDetectionTrack { @synchronized(self) { [_detections removeAllObjects]; } }
@end
