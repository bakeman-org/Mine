/* SPDX-License-Identifier: MIT */
#import "CAAnimationPrivate.h"
#import "../Foundation/FoundationPrivate.h"
#import <QuartzCore/CAFilter.h>
#include <math.h>

NSString *const kCAFilterColorMonochrome = @"colorMonochrome";
NSString *const kCAFilterGaussianBlur = @"gaussianBlur";
NSString *const kCAFilterColorSaturate = @"colorSaturate";
NSString *const kCAFilterColorInvert = @"colorInvert";
NSString *const kCAFilterColorBrightness = @"colorBrightness";
NSString *const kCAFilterColorContrast = @"colorContrast";

static BOOL isSupportedCAFilterType(NSString *type) {
    return [type isEqual:kCAFilterColorMonochrome] ||
           [type isEqual:kCAFilterGaussianBlur] ||
           [type isEqual:kCAFilterColorSaturate] ||
           [type isEqual:kCAFilterColorInvert] ||
           [type isEqual:kCAFilterColorBrightness] ||
           [type isEqual:kCAFilterColorContrast];
}

@interface CAFilter ()
@property(nonatomic) double inputAmount, inputBias, inputRadius;
@property(nonatomic) CGColorRef inputColor;
@end

@implementation CAFilter {
    NSString *_type;
    double _inputAmount, _inputBias, _inputRadius;
    CGColorRef _inputColor;
}
+ (instancetype)filterWithType:(NSString *)type {
    if (!isSupportedCAFilterType(type)) return nil;
    CAFilter *filter = [[[self alloc] init] autorelease];
    filter->_type = [type copy];
    if ([type isEqual:kCAFilterGaussianBlur]) filter->_inputRadius = 3.0;
    else if ([type isEqual:kCAFilterColorBrightness]) filter->_inputAmount = 0.0;
    return filter;
}
- (instancetype)init {
    if ((self = [super init])) {
        _enabled = YES;
        _inputAmount = 1;
        _inputRadius = 0;
        _inputColor = CGColorCreateGenericGray(1, 1);
    }
    return self;
}
- (NSString *)type { return _type; }
- (CGColorRef)inputColor { return _inputColor; }
- (id)valueForKey:(NSString *)key {
    if ([key isEqual:@"inputColor"]) return [[(id)_inputColor retain] autorelease];
    if ([key isEqual:@"inputRadius"]) return @(_inputRadius);
    return [super valueForKey:key];
}
- (void)setValue:(id)value forKey:(NSString *)key {
    if ([key isEqual:@"inputColor"]) {
        if (value && ![value isKindOfClass:(Class)CGColorGetTypeID()])
            mineRaise(NSInvalidArgumentException,@"Filter inputColor requires a CGColor");
        self.inputColor=(CGColorRef)value;
        return;
    }
    if ([key isEqual:@"inputRadius"]) {
        self.inputRadius = [value doubleValue];
        return;
    }
    [super setValue:value forKey:key];
}
- (void)setInputColor:(CGColorRef)color {
    if (color == _inputColor) return;
    CGColorRetain(color);
    CGColorRelease(_inputColor);
    _inputColor = color;
}
- (double)inputAmount { return _inputAmount; }
- (void)setInputAmount:(double)value {
    if (!isfinite(value)) return;
    if ([_type isEqual:kCAFilterColorMonochrome]) _inputAmount = fmin(1, fmax(0, value));
    else _inputAmount = value;
}
- (double)inputBias { return _inputBias; }
- (void)setInputBias:(double)value { if (isfinite(value)) _inputBias = value; }
- (double)inputRadius { return _inputRadius; }
- (void)setInputRadius:(double)value { if (isfinite(value)) _inputRadius = fmax(0, fmin(64, value)); }
- (id)copyWithZone:(NSZone *)zone {
    CAFilter *copy = [[self.class allocWithZone:zone] init];
    copy->_type = [_type copy];
    copy.name = self.name;
    copy.enabled = self.enabled;
    copy.inputColor = self.inputColor;
    copy.inputAmount = self.inputAmount;
    copy.inputBias = self.inputBias;
    copy.inputRadius = self.inputRadius;
    return copy;
}
- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeObject:_type forKey:@"type"];
    [coder encodeObject:self.name forKey:@"name"];
    [coder encodeBool:self.enabled forKey:@"enabled"];
    [coder encodeDouble:_inputAmount forKey:@"inputAmount"];
    [coder encodeDouble:_inputBias forKey:@"inputBias"];
    [coder encodeDouble:_inputRadius forKey:@"inputRadius"];
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGColorRef color = _inputColor ? CGColorCreateCopyByMatchingToColorSpace(space, kCGRenderingIntentDefault, _inputColor, NULL) : NULL;
    if (color) {
        const CGFloat *rgba = CGColorGetComponents(color);
        [coder encodeObject:@[@(rgba[0]), @(rgba[1]), @(rgba[2]), @(rgba[3])] forKey:@"inputColor"];
    }
    CGColorRelease(color);
    CGColorSpaceRelease(space);
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if (!(self = [self init])) return nil;
    NSString *type = [coder decodeObjectForKey:@"type"];
    if (!isSupportedCAFilterType(type)) { [self release]; return nil; }
    _type = [type copy];
    self.name = [coder decodeObjectForKey:@"name"];
    self.enabled = [coder decodeBoolForKey:@"enabled"];
    self.inputAmount = [coder decodeDoubleForKey:@"inputAmount"];
    self.inputBias = [coder decodeDoubleForKey:@"inputBias"];
    self.inputRadius = [coder decodeDoubleForKey:@"inputRadius"];
    NSArray *rgba = [coder decodeObjectForKey:@"inputColor"];
    if ([rgba isKindOfClass:NSArray.class] && rgba.count == 4) {
        CGFloat channels[4];
        for (unsigned i = 0; i < 4; ++i) channels[i] = [rgba[i] doubleValue];
        CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        CGColorRef color = CGColorCreate(space, channels);
        self.inputColor = color;
        CGColorRelease(color);
        CGColorSpaceRelease(space);
    }
    return self;
}
- (void)dealloc {
    [_type release];
    [_name release];
    CGColorRelease(_inputColor);
    [super dealloc];
}
@end

BOOL mineCALayerHasMonochromeFilter(CALayer *layer) {
    for (id value in layer.filters) {
        if (![value isKindOfClass:CAFilter.class] || ![value isEnabled]) continue;
        NSString *t = [value type];
        if (([t isEqual:kCAFilterColorMonochrome] && [(CAFilter *)value inputAmount] > 0) ||
            ([t isEqual:kCAFilterGaussianBlur] && [(CAFilter *)value inputRadius] > 0) ||
            [t isEqual:kCAFilterColorSaturate] || [t isEqual:kCAFilterColorInvert] ||
            [t isEqual:kCAFilterColorBrightness] || [t isEqual:kCAFilterColorContrast])
            return YES;
    }
    return NO;
}

static void applyMonochrome(CAFilter *filter, CGContextRef context) {
    CGColorRef tint = filter.inputColor ? CGColorCreateCopyByMatchingToColorSpace(CGBitmapContextGetColorSpace(context),
        kCGRenderingIntentDefault, filter.inputColor, NULL) : NULL;
    const CGFloat white[] = {1, 1, 1, 1};
    const CGFloat *color = tint ? CGColorGetComponents(tint) : white;
    uint8_t *data = CGBitmapContextGetData(context);
    size_t width = CGBitmapContextGetWidth(context), height = CGBitmapContextGetHeight(context);
    size_t stride = CGBitmapContextGetBytesPerRow(context);
    double amount = filter.inputAmount, bias = filter.inputBias;
    for (size_t y = 0; y < height; ++y) for (size_t x = 0; x < width; ++x) {
        uint8_t *p = data + y * stride + x * 4;
        double alpha = p[3];
        if (!alpha) continue;
        double luma = fmin(alpha, fmax(0, .2126 * p[2] + .7152 * p[1] + .0722 * p[0] + alpha * bias));
        for (unsigned c = 0; c < 3; ++c)
            p[c] = (uint8_t)lround(fmin(alpha, fmax(0, p[c] * (1 - amount) + luma * color[2 - c] * amount)));
    }
    CGColorRelease(tint);
}

static void applyGaussianBlur(CAFilter *filter, CGContextRef context) {
    double radius = filter.inputRadius;
    if (!(radius > 0.0)) return;
    uint8_t *data = CGBitmapContextGetData(context);
    size_t width = CGBitmapContextGetWidth(context), height = CGBitmapContextGetHeight(context);
    size_t stride = CGBitmapContextGetBytesPerRow(context);
    if (!data || !width || !height) return;
    int half = (int)ceil(fmin(radius, 32.0) * 2.0);
    if (half < 1) half = 1;
    double *weights = (double *)malloc((size_t)(2 * half + 1) * sizeof(double));
    double *tmp = (double *)malloc(width * height * 4 * sizeof(double));
    if (!weights || !tmp) { free(weights); free(tmp); return; }
    double sum = 0.0, denom = 2.0 * radius * radius;
    for (int i = -half; i <= half; ++i) {
        weights[i + half] = exp(-(double)(i * i) / denom);
        sum += weights[i + half];
    }
    for (int i = 0; i <= 2 * half; ++i) weights[i] /= sum;
    for (size_t y = 0; y < height; ++y) {
        for (size_t x = 0; x < width; ++x) {
            double acc[4] = {0, 0, 0, 0};
            for (int k = -half; k <= half; ++k) {
                int sx = (int)x + k;
                if (sx < 0) sx = 0; else if ((size_t)sx >= width) sx = (int)width - 1;
                const uint8_t *p = data + y * stride + (size_t)sx * 4;
                double w = weights[k + half];
                for (int c = 0; c < 4; ++c) acc[c] += p[c] * w;
            }
            double *dst = tmp + (y * width + x) * 4;
            for (int c = 0; c < 4; ++c) dst[c] = acc[c];
        }
    }
    for (size_t y = 0; y < height; ++y) {
        for (size_t x = 0; x < width; ++x) {
            double acc[4] = {0, 0, 0, 0};
            for (int k = -half; k <= half; ++k) {
                int sy = (int)y + k;
                if (sy < 0) sy = 0; else if ((size_t)sy >= height) sy = (int)height - 1;
                const double *p = tmp + ((size_t)sy * width + x) * 4;
                double w = weights[k + half];
                for (int c = 0; c < 4; ++c) acc[c] += p[c] * w;
            }
            uint8_t *q = data + y * stride + x * 4;
            for (int c = 0; c < 4; ++c) q[c] = (uint8_t)lround(fmin(255.0, fmax(0.0, acc[c])));
        }
    }
    free(weights);
    free(tmp);
}

static void applyColorAdjustment(CAFilter *filter, CGContextRef context) {
    uint8_t *data = CGBitmapContextGetData(context);
    size_t width = CGBitmapContextGetWidth(context), height = CGBitmapContextGetHeight(context);
    size_t stride = CGBitmapContextGetBytesPerRow(context);
    if (!data || !width || !height) return;
    NSString *type = filter.type;
    double amt = filter.inputAmount;
    for (size_t y = 0; y < height; ++y) for (size_t x = 0; x < width; ++x) {
        uint8_t *p = data + y * stride + x * 4;
        double alpha = p[3];
        if (!alpha) continue;
        if ([type isEqual:kCAFilterColorInvert]) {
            for (int c = 0; c < 3; ++c) p[c] = (uint8_t)lround(fmin(alpha, fmax(0.0, alpha - p[c])));
        } else if ([type isEqual:kCAFilterColorSaturate]) {
            double luma = .2126 * p[2] + .7152 * p[1] + .0722 * p[0];
            for (int c = 0; c < 3; ++c)
                p[c] = (uint8_t)lround(fmin(alpha, fmax(0.0, luma + (p[c] - luma) * amt)));
        } else if ([type isEqual:kCAFilterColorBrightness]) {
            double delta = alpha * amt;
            for (int c = 0; c < 3; ++c)
                p[c] = (uint8_t)lround(fmin(alpha, fmax(0.0, p[c] + delta)));
        } else if ([type isEqual:kCAFilterColorContrast]) {
            double half = alpha * 0.5;
            for (int c = 0; c < 3; ++c)
                p[c] = (uint8_t)lround(fmin(alpha, fmax(0.0, (p[c] - half) * amt + half)));
        }
    }
}

void mineCAApplyLayerFilters(CALayer *layer, CGContextRef context) {
    for (id value in layer.filters) {
        if (![value isKindOfClass:CAFilter.class] || ![value isEnabled]) continue;
        CAFilter *f = (CAFilter *)value;
        NSString *t = f.type;
        if ([t isEqual:kCAFilterColorMonochrome] && f.inputAmount > 0) applyMonochrome(f, context);
        else if ([t isEqual:kCAFilterGaussianBlur] && f.inputRadius > 0) applyGaussianBlur(f, context);
        else if ([t isEqual:kCAFilterColorSaturate] || [t isEqual:kCAFilterColorInvert] ||
                 [t isEqual:kCAFilterColorBrightness] || [t isEqual:kCAFilterColorContrast])
            applyColorAdjustment(f, context);
    }
}
