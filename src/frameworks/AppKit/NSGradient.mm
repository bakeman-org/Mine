/* SPDX-License-Identifier: MIT */
#import "MinePaths.hpp"
#import <AppKit/NSGradient.h>
#include <cstdarg>

namespace {
struct RGBA {
    double red, green, blue, alpha;
};
using Stop = mine_ui_gpu_gradient_stop;
Stop colorStop(NSColor *c, double location) {
    if (![c isKindOfClass:NSColor.class] || !(location >= 0 && location <= 1))
        mineRaise(NSInvalidArgumentException, @"Invalid gradient stop");
    return {location, c.redComponent, c.greenComponent, c.blueComponent, c.alphaComponent};
}
RGBA stopColor(const Stop &stop) { return {stop.red, stop.green, stop.blue, stop.alpha}; }
RGBA sample(const Stop *stops, size_t count, double position, bool linear = false) {
    auto end = std::upper_bound(stops, stops+count, position,
                                [](double v, const Stop &stop) { return v < stop.location; });
    if (end == stops)
        return stopColor(*end);
    auto start = end - 1;
    if (end == stops+count)
        return stopColor(*start);
    double fraction = (position - start->location) / (end->location - start->location);
    auto mix = [fraction](double a, double b) { return a + (b - a) * fraction; };
    const auto &a = *start, &b = *end;
    auto colorMix = [mix,linear](double left,double right) {
        if (!linear) return mix(left,right);
        auto decode = [](double v) { return v<=.04045 ? v/12.92 : pow((v+.055)/1.055,2.4); };
        double value = mix(decode(left),decode(right));
        return value<=.0031308 ? 12.92*value : 1.055*pow(value,1./2.4)-.055;
    };
    return {colorMix(a.red, b.red), colorMix(a.green, b.green), colorMix(a.blue, b.blue), mix(a.alpha, b.alpha)};
}
uint32_t pixel(RGBA c) {
    auto byte = [](double x) { return (unsigned)(std::clamp(x, 0., 1.) * 255 + .5); };
    unsigned a = byte(c.alpha);
    return (a << 24) | (((byte(c.red) * a + 127) / 255) << 16) |
           (((byte(c.green) * a + 127) / 255) << 8) | ((byte(c.blue) * a + 127) / 255);
}
} // namespace
void mineDrawCanvasGradient(NSBezierPath *path, const struct mine_ui_gpu_gradient *gradient,
                            const Stop *stops, NSUInteger count) {
    NSGraphicsContext *ctx = NSGraphicsContext.currentContext;
    NSRect bounds = path.bounds;
    if (!ctx || NSIsEmptyRect(bounds) || !count) return;
    [ctx mineShadowForDrawing:^{ mineDrawCanvasGradient(path,gradient,stops,count); }];
    [ctx saveGraphicsState];
    @try {
        [path addClip];
        MineCanvas canvas = ctx.mineCanvas;
        NSRect region = NSIntersectionRect(canvas.clip,canvas.baseClip);
        if (NSIsEmptyRect(region) || canvas.transform.m11*canvas.transform.m22 == canvas.transform.m12*canvas.transform.m21)
            return;
        if (canvas.gpu) {
            if (ctx.mineGPUFailure) return;
            auto state = mineGPUState(canvas,0xffffffff,MINE_UI_SOURCE_OVER);
            struct mine_ui_gpu_rect rectangle = {bounds.origin.x,bounds.origin.y,bounds.size.width,bounds.size.height};
            if (count>UINT32_MAX || mine_ui_gpu_gradient(canvas.gpu,&state,&rectangle,gradient,stops,(uint32_t)count))
                [ctx mineRequireCPU:@"GPU gradient drawing failed"];
            return;
        }
        NSAffineTransform *inverse = [NSAffineTransform transform];
        inverse.transformStruct = canvas.transform;
        [inverse invert];
        auto map = inverse.transformStruct;
        NSPoint center = NSMakePoint(gradient->center_x,gradient->center_y);
        NSPoint axis = NSMakePoint(gradient->axis_x,gradient->axis_y);
        const double denominator = gradient->denominator;
        for (int y = floor(NSMinY(region)); y < ceil(NSMaxY(region)); ++y)
            for (int x = floor(NSMinX(region)); x < ceil(NSMaxX(region)); ++x) {
                size_t i = (canvas.height - 1 - y) * canvas.width + x;
                unsigned coverage = canvas.mask ? canvas.mask[i] : 255;
                if (!coverage) continue;
                auto p = mine::path::sub(mineTransformPoint(map, NSMakePoint(x + .5, y + .5)), center);
                double position;
                switch (gradient->radial) {
                case MINE_UI_GRADIENT_RADIAL: position = (hypot(p.x,p.y)-axis.x)/denominator; break;
                case MINE_UI_GRADIENT_FOCAL: {
                    double projection = mine::path::dot(p,axis);
                    position = (sqrt(projection*projection+denominator*mine::path::dot(p,p))-projection)/denominator;
                    break;
                }
                case MINE_UI_GRADIENT_ANGULAR: {
                    constexpr double turn = 6.28318530717958647692;
                    double angle = atan2(p.y,p.x)-axis.x;
                    angle = fmod(denominator<0 ? -angle : angle,turn);
                    if (angle<0) angle+=turn;
                    double span = fabs(denominator);
                    position = angle<=span ? angle/span : angle>(turn+span)*.5 ? 0 : 1;
                    break;
                }
                default: position = .5 + mine::path::dot(p,axis)/denominator;
                }
                if (gradient->reserved & MINE_UI_GRADIENT_MIRROR) {
                    position = fmod(position,2);
                    if (position < 0) position+=2;
                    if (position > 1) position=2-position;
                } else if (gradient->reserved & MINE_UI_GRADIENT_REPEAT) position -= floor(position);
                const bool linear = gradient->reserved & MINE_UI_GRADIENT_LINEAR_COLOR;
                canvas.pixels[i] = mine::path::composite(canvas.pixels[i],pixel(sample(stops,count,position,linear)),coverage,false);
            }
    } @finally {
        [ctx restoreGraphicsState];
    }
}
@implementation NSGradient {
    std::vector<Stop> _stops;
}
- (instancetype)initWithStartingColor:(NSColor *)start endingColor:(NSColor *)end {
    return [self initWithColors:@[ start, end ]];
}
- (instancetype)initWithColors:(NSArray *)colors {
    if (!(self = [super init]))
        return nil;
    if (colors.count < 2) {
        [self release];
        return nil;
    }
    for (NSUInteger i = 0; i < colors.count; ++i)
        _stops.push_back(colorStop(colors[i], (double)i / (colors.count - 1)));
    return self;
}
- (instancetype)initWithColorsAndLocations:(NSColor *)first, ... {
    if (!(self = [super init]))
        return nil;
    va_list args;
    va_start(args, first);
    @try {
        for (NSColor *c = first; c; c = va_arg(args, NSColor *))
            _stops.push_back(colorStop(c, va_arg(args, double)));
    } @finally {
        va_end(args);
    }
    if (_stops.size() < 2) {
        [self release];
        return nil;
    }
    std::stable_sort(_stops.begin(), _stops.end(),
                     [](const Stop &a, const Stop &b) { return a.location < b.location; });
    return self;
}
- (id)copyWithZone:(NSZone *)zone {
    return [self retain];
}
- (NSInteger)numberOfColorStops {
    return _stops.size();
}
- (NSColor *)interpolatedColorAtLocation:(CGFloat)value {
    if (_stops.empty())
        return nil;
    auto c = sample(_stops.data(), _stops.size(), value);
    return [NSColor colorWithSRGBRed:c.red green:c.green blue:c.blue alpha:c.alpha];
}
- (void)mineDraw:(NSBezierPath *)path axis:(NSPoint)axis radial:(BOOL)radial {
    NSRect bounds = path.bounds;
    if (NSIsEmptyRect(bounds) || _stops.empty())
        return;
    const NSPoint center = NSMakePoint(NSMidX(bounds), NSMidY(bounds));
    const double w = bounds.size.width / 2, h = bounds.size.height / 2;
    if (radial) {
        axis.x *= w;
        axis.y *= h;
    }
    // P lies on the intermediate circle when |P - center - t*axis| = t*radius.
    double radiusX = w + std::abs(axis.x), radiusY = h + std::abs(axis.y);
    double denominator = radial
                             ? radiusX * radiusX + radiusY * radiusY - mine::path::dot(axis, axis)
                             : 2 * (w * std::abs(axis.x) + h * std::abs(axis.y));
    if (!(denominator > 0))
        return;
    const struct mine_ui_gpu_gradient gradient = {center.x,center.y,axis.x,axis.y,denominator,
        radial ? MINE_UI_GRADIENT_FOCAL : MINE_UI_GRADIENT_LINEAR,0};
    mineDrawCanvasGradient(path,&gradient,_stops.data(),_stops.size());
}
- (void)drawInBezierPath:(NSBezierPath *)path angle:(CGFloat)angle {
    double radians = angle * 3.14159265358979323846 / 180;
    [self mineDraw:path axis:NSMakePoint(cos(radians), sin(radians)) radial:NO];
}
- (void)drawInRect:(NSRect)rect angle:(CGFloat)angle {
    [self drawInBezierPath:[NSBezierPath bezierPathWithRect:rect] angle:angle];
}
- (void)drawInBezierPath:(NSBezierPath *)path relativeCenterPosition:(NSPoint)p {
    [self mineDraw:path axis:p radial:YES];
}
- (void)drawInRect:(NSRect)rect relativeCenterPosition:(NSPoint)p {
    [self drawInBezierPath:[NSBezierPath bezierPathWithRect:rect] relativeCenterPosition:p];
}
@end
