/* SPDX-License-Identifier: MIT */
#import <PencilKit/PencilKit.h>
#import <AppKit/NSBezierPath.h>
#import <AppKit/NSColor.h>
#import <AppKit/NSGraphicsContext.h>
#import <AppKit/NSImage.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>

PKInkType const PKInkTypePen = @"com.apple.ink.pen";
PKInkType const PKInkTypePencil = @"com.apple.ink.pencil";
PKInkType const PKInkTypeMarker = @"com.apple.ink.marker";
PKInkType const PKInkTypeWatercolor = @"com.apple.ink.watercolor";

enum { maxControlPoints = 65536, maxArchiveBytes = 64 * 1024 * 1024, distanceSamplesPerPoint = 8 };

static void invalidArgument(NSString *reason) __attribute__((noreturn));
static void invalidArgument(NSString *reason) {
    @throw [NSException exceptionWithName:NSInvalidArgumentException reason:reason userInfo:nil];
}

static NSUInteger minimumIndex(NSUInteger a, NSUInteger b) { return a < b ? a : b; }

static BOOL finitePoint(CGPoint p) {
    return isfinite(p.x) && isfinite(p.y);
}

static BOOL finiteTransform(CGAffineTransform t) {
    return isfinite(t.a) && isfinite(t.b) && isfinite(t.c) && isfinite(t.d) &&
           isfinite(t.tx) && isfinite(t.ty);
}

static double clampUnit(double v) {
    return fmax(0, fmin(v, 1));
}

@implementation PKInk {
    PKInkType _inkType;
    NSColor *_color;
}
@synthesize inkType = _inkType, color = _color;

- (instancetype)initWithInkType:(PKInkType)type color:(NSColor *)color {
    if (!(self = [super init])) return nil;
    if (![type isKindOfClass:NSString.class] || !type.length || ![color isKindOfClass:NSColor.class]) {
        [self release];
        return nil;
    }
    _inkType = [type copy];
    _color = [color retain];
    return self;
}

- (id)copyWithZone:(NSZone *)zone { return [self retain]; }

- (void)dealloc {
    [_inkType release];
    [_color release];
    [super dealloc];
}
@end

enum SampleComponent { X, Y, Time, Width, Height, Opacity, Force, Azimuth, Altitude, SecondaryScale, SampleCount };
typedef struct { double v[SampleCount]; } PKSample;

static BOOL validSample(PKSample p) {
    for (unsigned i = 0; i < SampleCount; i++)
        if (!isfinite(p.v[i])) return NO;
    return p.v[Width] >= 0 && p.v[Height] >= 0 && p.v[SecondaryScale] >= 0;
}

static PKSample mixSamples(PKSample a, PKSample b, double t) {
    PKSample out;
    for (unsigned i = 0; i < SampleCount; i++)
        out.v[i] = (1 - t) * a.v[i] + t * b.v[i];
    return out;
}

static CGPoint locationOf(PKSample p) { return NSMakePoint(p.v[X], p.v[Y]); }

@interface PKStrokePoint () { @package PKSample _sample; }
@end

@implementation PKStrokePoint
- (instancetype)initWithLocation:(CGPoint)p timeOffset:(NSTimeInterval)time size:(CGSize)size
    opacity:(CGFloat)opacity force:(CGFloat)force azimuth:(CGFloat)azimuth altitude:(CGFloat)altitude {
    return [self initWithLocation:p timeOffset:time size:size opacity:opacity force:force azimuth:azimuth
                         altitude:altitude secondaryScale:1];
}

- (instancetype)initWithLocation:(CGPoint)p timeOffset:(NSTimeInterval)time size:(CGSize)size
    opacity:(CGFloat)opacity force:(CGFloat)force azimuth:(CGFloat)azimuth altitude:(CGFloat)altitude
    secondaryScale:(CGFloat)secondaryScale {
    if (!(self = [super init])) return nil;
    _sample = (PKSample){{p.x, p.y, time, size.width, size.height, opacity, force, azimuth, altitude, secondaryScale}};
    if (!validSample(_sample)) {
        [self release];
        return nil;
    }
    return self;
}

- (CGPoint)location { return locationOf(_sample); }
- (NSTimeInterval)timeOffset { return _sample.v[Time]; }
- (CGSize)size { return NSMakeSize(_sample.v[Width], _sample.v[Height]); }
- (CGFloat)opacity { return _sample.v[Opacity]; }
- (CGFloat)force { return _sample.v[Force]; }
- (CGFloat)azimuth { return _sample.v[Azimuth]; }
- (CGFloat)altitude { return _sample.v[Altitude]; }
- (CGFloat)secondaryScale { return _sample.v[SecondaryScale]; }
- (id)copyWithZone:(NSZone *)zone { return [self retain]; }
@end

static PKStrokePoint *pointFromSample(PKSample p) {
    return [[[PKStrokePoint alloc] initWithLocation:locationOf(p) timeOffset:p.v[Time]
        size:NSMakeSize(p.v[Width], p.v[Height]) opacity:p.v[Opacity] force:p.v[Force]
        azimuth:p.v[Azimuth] altitude:p.v[Altitude] secondaryScale:p.v[SecondaryScale]] autorelease];
}

@implementation PKFloatRange
@synthesize lowerBound = _lowerBound, upperBound = _upperBound;
- (instancetype)initWithLowerBound:(CGFloat)lower upperBound:(CGFloat)upper {
    if (!(self = [super init])) return nil;
    if (!isfinite(lower) || !isfinite(upper) || lower > upper) {
        [self release];
        return nil;
    }
    _lowerBound = lower;
    _upperBound = upper;
    return self;
}
- (id)copyWithZone:(NSZone *)zone { return [self retain]; }
@end

@interface PKStrokePath () {
    NSArray<PKStrokePoint *> *_controlPoints;
    NSDate *_creationDate;
    double *_arcLengths;
    NSUInteger _arcCount;
}
- (PKSample)sampleAt:(CGFloat)parameter;
@end

@implementation PKStrokePath
@synthesize creationDate = _creationDate;

- (instancetype)initWithControlPoints:(NSArray<PKStrokePoint *> *)points creationDate:(NSDate *)date {
    if (!(self = [super init])) return nil;
    if (![points isKindOfClass:NSArray.class] || points.count > maxControlPoints ||
        ![date isKindOfClass:NSDate.class] || !isfinite(date.timeIntervalSinceReferenceDate)) {
        [self release];
        return nil;
    }
    _controlPoints = [points copy];
    _creationDate = [date copy];
    double previous = -INFINITY;
    for (PKStrokePoint *point in _controlPoints) {
        if (![point isKindOfClass:PKStrokePoint.class] || point.timeOffset < previous) {
            [self release];
            return nil;
        }
        previous = point.timeOffset;
    }
    if (self.count > 1) _arcCount = (self.count - 1) * distanceSamplesPerPoint + 1;
    return self;
}

- (NSUInteger)count { return _controlPoints.count; }
- (PKStrokePoint *)pointAtIndex:(NSUInteger)index { return [_controlPoints objectAtIndex:index]; }
- (PKStrokePoint *)objectAtIndexedSubscript:(NSUInteger)index { return [self pointAtIndex:index]; }

- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)state
    objects:(id *)objects count:(NSUInteger)count {
    return [_controlPoints countByEnumeratingWithState:state objects:objects count:count];
}

- (CGFloat)clampedParameter:(CGFloat)parameter {
    if (isnan(parameter) || self.count == 0) return 0;
    return fmax(0, fmin(parameter, self.count - 1));
}

/* Open-uniform B-spline, evaluated by de Boor with clamped endpoint knots. */
static double knot(NSUInteger index, NSUInteger degree, NSUInteger spans) {
    if (index <= degree) return 0;
    return fmin(index - degree, spans);
}

- (PKSample)sampleAt:(CGFloat)parameter {
    NSUInteger count = self.count;
    parameter = [self clampedParameter:parameter];
    if (!count) return (PKSample){0};
    if (parameter == 0) return [self pointAtIndex:0]->_sample;
    if (parameter == count - 1) return [self pointAtIndex:count - 1]->_sample;
    NSUInteger degree = minimumIndex(3, count - 1), spans = count - degree;
    double u = parameter * spans / (count - 1);
    NSUInteger span = minimumIndex((NSUInteger)floor(u) + degree, count - 1);
    PKSample buffer[4];
    for (NSUInteger j = 0; j <= degree; j++)
        buffer[j] = [self pointAtIndex:span - degree + j]->_sample;
    for (NSUInteger level = 1; level <= degree; level++) {
        for (NSUInteger j = degree; j >= level; j--) {
            NSUInteger i = span - degree + j;
            double left = knot(i, degree, spans);
            double right = knot(i + degree - level + 1, degree, spans);
            buffer[j] = mixSamples(buffer[j - 1], buffer[j], (u - left) / (right - left));
        }
    }
    return buffer[degree];
}

- (PKStrokePoint *)interpolatedPointAt:(CGFloat)parameter {
    return self.count ? pointFromSample([self sampleAt:parameter]) : nil;
}

- (CGPoint)interpolatedLocationAt:(CGFloat)parameter { return locationOf([self sampleAt:parameter]); }

- (const double *)arcLengths {
    @synchronized (self) {
        if (_arcLengths) return _arcLengths;
        double *lengths = calloc(_arcCount, sizeof(*lengths));
        if (!lengths) return NULL;
        CGPoint previous = [self pointAtIndex:0].location;
        for (NSUInteger i = 1; i < _arcCount; i++) {
            CGPoint p = locationOf([self sampleAt:(double)i / distanceSamplesPerPoint]);
            lengths[i] = lengths[i - 1] + hypot(p.x - previous.x, p.y - previous.y);
            if (!isfinite(lengths[i])) { free(lengths); return NULL; }
            previous = p;
        }
        _arcLengths = lengths;
        return lengths;
    }
}

- (CGFloat)parametricValue:(CGFloat)parameter offsetByDistance:(CGFloat)distance {
    parameter = [self clampedParameter:parameter];
    if (!_arcCount || !distance || isnan(distance)) return parameter;
    const double *arc = [self arcLengths];
    if (!arc) return parameter;
    double index = parameter * distanceSamplesPerPoint;
    NSUInteger base = (NSUInteger)floor(index), next = minimumIndex(base + 1, _arcCount - 1);
    double value = arc[base] + (arc[next] - arc[base]) * (index - base) + distance;
    if (value <= 0) return 0;
    if (value >= arc[_arcCount - 1]) return self.count - 1;
    NSUInteger lo = 0, hi = _arcCount - 1;
    while (hi - lo > 1) {
        NSUInteger mid = lo + (hi - lo) / 2;
        if (arc[mid] < value) lo = mid; else hi = mid;
    }
    double fraction = (value - arc[lo]) / (arc[hi] - arc[lo]);
    return (lo + fraction) / distanceSamplesPerPoint;
}

- (CGFloat)parametricValue:(CGFloat)parameter offsetByTime:(NSTimeInterval)time {
    parameter = [self clampedParameter:parameter];
    if (self.count < 2 || !time || isnan(time)) return parameter;
    double value = [self sampleAt:parameter].v[Time] + time;
    double lo = 0, hi = self.count - 1;
    if (value <= [self pointAtIndex:0].timeOffset) return lo;
    if (value >= [self pointAtIndex:self.count - 1].timeOffset) return hi;
    for (unsigned i = 0; i < 40; i++) {
        double mid = (lo + hi) / 2;
        if ([self sampleAt:mid].v[Time] < value) lo = mid; else hi = mid;
    }
    return (lo + hi) / 2;
}

typedef enum { StepParameter, StepTime, StepDistance } StepKind;
- (void)enumerateRange:(PKFloatRange *)range step:(double)step kind:(StepKind)kind
    usingBlock:(PKStrokePointEnumerator)block {
    if (!self.count || !block || !isfinite(step) || step <= 0) return;
    double current = [self clampedParameter:range ? range.lowerBound : 0];
    double upper = [self clampedParameter:range ? range.upperBound : self.count - 1];
    while (current <= upper) {
        BOOL stop = NO;
        @autoreleasepool { block([self interpolatedPointAt:current], &stop); }
        if (stop || current == upper) break;
        double next = current + step;
        if (kind == StepDistance) next = [self parametricValue:current offsetByDistance:step];
        if (kind == StepTime) next = [self parametricValue:current offsetByTime:step];
        if (next <= current) break;
        current = next;
    }
}
- (void)enumerateInterpolatedPointsInRange:(PKFloatRange *)range strideByDistance:(CGFloat)step
    usingBlock:(PKStrokePointEnumerator)block {
    [self enumerateRange:range step:step kind:StepDistance usingBlock:block];
}
- (void)enumerateInterpolatedPointsInRange:(PKFloatRange *)range strideByTime:(NSTimeInterval)step
    usingBlock:(PKStrokePointEnumerator)block {
    [self enumerateRange:range step:step kind:StepTime usingBlock:block];
}
- (void)enumerateInterpolatedPointsInRange:(PKFloatRange *)range strideByParametricStep:(CGFloat)step
    usingBlock:(PKStrokePointEnumerator)block {
    [self enumerateRange:range step:step kind:StepParameter usingBlock:block];
}

- (id)copyWithZone:(NSZone *)zone { return [self retain]; }
- (void)dealloc {
    free(_arcLengths);
    [_creationDate release];
    [_controlPoints release];
    [super dealloc];
}
@end

static BOOL isWatercolor(PKInk *ink) { return [ink.inkType isEqualToString:PKInkTypeWatercolor]; }

@interface PKStroke ()
- (void)drawInCurrentContext;
@end

@implementation PKStroke {
    PKInk *_ink;
    PKStrokePath *_path;
    CGAffineTransform _transform;
    NSBezierPath *_mask;
    uint32_t _randomSeed;
    CGRect _renderBounds;
}
@synthesize ink = _ink, path = _path, transform = _transform, randomSeed = _randomSeed, renderBounds = _renderBounds;

- (instancetype)initWithInk:(PKInk *)ink strokePath:(PKStrokePath *)path
    transform:(CGAffineTransform)transform mask:(NSBezierPath *)mask {
    return [self initWithInk:ink strokePath:path transform:transform mask:mask randomSeed:arc4random()];
}

- (instancetype)initWithInk:(PKInk *)ink strokePath:(PKStrokePath *)path
    transform:(CGAffineTransform)transform mask:(NSBezierPath *)mask randomSeed:(uint32_t)seed {
    if (!(self = [super init])) return nil;
    if (![ink isKindOfClass:PKInk.class] || ![path isKindOfClass:PKStrokePath.class] ||
        (mask && ![mask isKindOfClass:NSBezierPath.class]) || !finiteTransform(transform)) {
        [self release];
        return nil;
    }
    _ink = [ink retain];
    _path = [path retain];
    _mask = [mask copy];
    _transform = transform;
    _randomSeed = seed;
    _renderBounds = CGRectNull;
    // B-spline center positions stay inside their control hull. Expand in
    // device coordinates by a conservative rotated elliptical brush radius.
    if (path.count) {
        double minX = INFINITY, minY = INFINITY, maxX = -INFINITY, maxY = -INFINITY, radius = 0, secondary = 0;
        for (PKStrokePoint *point in path) {
            CGPoint p = CGPointApplyAffineTransform(point.location, transform);
            if (!finitePoint(p)) { [self release]; return nil; }
            minX = fmin(minX, p.x); minY = fmin(minY, p.y);
            maxX = fmax(maxX, p.x); maxY = fmax(maxY, p.y);
            radius = fmax(radius, fmax(point.size.width, point.size.height) * .5);
            secondary = fmax(secondary, point.secondaryScale);
        }
        if (isWatercolor(ink)) radius *= 1 + .15 * fmin(secondary, 2);
        double x = radius * hypot(transform.a, transform.c);
        double y = radius * hypot(transform.b, transform.d);
        _renderBounds = NSMakeRect(minX - x, minY - y, maxX - minX + 2 * x, maxY - minY + 2 * y);
        if (!finitePoint(_renderBounds.origin) || !isfinite(_renderBounds.size.width) ||
            !isfinite(_renderBounds.size.height)) { [self release]; return nil; }
        if (_mask) _renderBounds = CGRectIntersection(_renderBounds, CGRectApplyAffineTransform(_mask.bounds, transform));
    }
    return self;
}

- (NSBezierPath *)mask { return [[_mask copy] autorelease]; }

typedef struct { CGPoint center, xAxis, yAxis; } BrushTip;

static BrushTip brushTip(PKSample point, BOOL wash) {
    double scale = wash ? 1 + .15 * fmin(point.v[SecondaryScale], 2) : 1;
    double w = point.v[Width] * .5 * scale, h = point.v[Height] * .5 * scale;
    double c = cos(point.v[Azimuth]), s = sin(point.v[Azimuth]);
    return (BrushTip){locationOf(point), {w*c, w*s}, {-h*s, h*c}};
}

static void addTip(NSBezierPath *path, BrushTip tip) {
    const double k = .5522847498307936; // four cubic arcs approximate an ellipse
    const CGPoint o = tip.center, x = tip.xAxis, y = tip.yAxis;
    CGPoint ends[] = {{o.x+x.x,o.y+x.y},{o.x+y.x,o.y+y.y},{o.x-x.x,o.y-x.y},{o.x-y.x,o.y-y.y}};
    CGPoint tangents[] = {y, {-x.x,-x.y}, {-y.x,-y.y}, x};
    [path moveToPoint:ends[0]];
    for (unsigned i = 0; i < 4; i++) {
        unsigned j = (i + 1) % 4;
        [path curveToPoint:ends[j]
            controlPoint1:NSMakePoint(ends[i].x+k*tangents[i].x, ends[i].y+k*tangents[i].y)
            controlPoint2:NSMakePoint(ends[j].x-k*tangents[j].x, ends[j].y-k*tangents[j].y)];
    }
    [path closePath];
}

static CGPoint sideOfTip(BrushTip tip, CGPoint normal) {
    double x = tip.xAxis.x*normal.x + tip.xAxis.y*normal.y;
    double y = tip.yAxis.x*normal.x + tip.yAxis.y*normal.y;
    double support = hypot(x, y);
    if (support == 0) return NSZeroPoint;
    return NSMakePoint((x*tip.xAxis.x+y*tip.yAxis.x)/support, (x*tip.xAxis.y+y*tip.yAxis.y)/support);
}

static void joinTips(NSBezierPath *path, BrushTip a, BrushTip b) {
    double dx = b.center.x-a.center.x, dy = b.center.y-a.center.y, length = hypot(dx, dy);
    if (length == 0) return;
    CGPoint normal = NSMakePoint(-dy/length, dx/length);
    CGPoint u = sideOfTip(a, normal), v = sideOfTip(b, normal);
    [path moveToPoint:NSMakePoint(a.center.x-u.x,a.center.y-u.y)];
    [path lineToPoint:NSMakePoint(b.center.x-v.x,b.center.y-v.y)];
    [path lineToPoint:NSMakePoint(b.center.x+v.x,b.center.y+v.y)];
    [path lineToPoint:NSMakePoint(a.center.x+u.x,a.center.y+u.y)];
    [path closePath];
}

- (void)drawPass:(BOOL)wash alpha:(CGFloat)alpha {
    NSBezierPath *outline = [NSBezierPath bezierPath];
    NSUInteger steps = (_path.count - 1) * distanceSamplesPerPoint;
    BrushTip previous = brushTip([_path sampleAt:0], wash);
    addTip(outline, previous);
    double opacity = clampUnit([_path sampleAt:0].v[Opacity]);
    for (NSUInteger i = 1; i <= steps; i++) {
        PKSample point = [_path sampleAt:(double)i / distanceSamplesPerPoint];
        BrushTip current = brushTip(point, wash);
        joinTips(outline, previous, current);
        addTip(outline, current);
        opacity += clampUnit(point.v[Opacity]);
        previous = current;
    }
    CGFloat effectiveAlpha = _ink.color.alphaComponent * alpha * opacity / (steps + 1);
    if (effectiveAlpha > 0) {
        [[_ink.color colorWithAlphaComponent:effectiveAlpha] setFill];
        [outline fill];
    }
}

- (void)drawInCurrentContext {
    if (!_path.count) return;
    [NSGraphicsContext saveGraphicsState];
    @try {
        NSAffineTransform *transform = [NSAffineTransform transform];
        transform.transformStruct = (NSAffineTransformStruct){_transform.a,_transform.b,_transform.c,
                                                               _transform.d,_transform.tx,_transform.ty};
        [transform concat];
        [_mask addClip];
        BOOL watercolor = isWatercolor(_ink);
        if (watercolor) [self drawPass:YES alpha:.22];
        [self drawPass:NO alpha:watercolor ? .55 : 1];
    } @finally { [NSGraphicsContext restoreGraphicsState]; }
}

- (id)copyWithZone:(NSZone *)zone { return [self retain]; }
- (void)dealloc {
    [_ink release];
    [_path release];
    [_mask release];
    [super dealloc];
}
@end

/* MINEPKD1: fixed-endian header, stroke count, UTF-8 ink, sRGB, transform,
   seed/date, optional Bezier mask, then ten doubles per control point. */
static const uint8_t archiveMagic[] = {'M','I','N','E','P','K','D','1'};
typedef struct { const uint8_t *data; NSUInteger length; NSUInteger offset; } ArchiveReader;

static BOOL readBytes(ArchiveReader *r, void *out, NSUInteger count) {
    if (count > r->length - r->offset) return NO;
    memcpy(out, r->data + r->offset, count);
    r->offset += count;
    return YES;
}

static void writeWord(NSMutableData *out, uint64_t word, unsigned size) {
    uint8_t bytes[8];
    for (unsigned i = 0; i < size; i++) bytes[i] = (uint8_t)(word >> (8 * i));
    [out appendBytes:bytes length:size];
}

static BOOL readWord(ArchiveReader *r, uint64_t *word, unsigned size) {
    uint8_t bytes[8];
    if (!readBytes(r, bytes, size)) return NO;
    *word = 0;
    for (unsigned i = 0; i < size; i++) *word |= (uint64_t)bytes[i] << (8 * i);
    return YES;
}

static void writeDouble(NSMutableData *out, double value) {
    uint64_t word;
    memcpy(&word, &value, sizeof(word));
    writeWord(out, word, 8);
}

static BOOL readDouble(ArchiveReader *r, double *value) {
    uint64_t word;
    if (!readWord(r, &word, 8)) return NO;
    memcpy(value, &word, sizeof(word));
    return isfinite(*value);
}

static NSUInteger pathPointCount(NSBezierPathElement type) {
    if (type == NSCurveToBezierPathElement) return 3;
    return type == NSClosePathBezierPathElement ? 0 : 1;
}

static BOOL writeStroke(NSMutableData *out, PKStroke *stroke) {
    NSData *type = [stroke.ink.inkType dataUsingEncoding:NSUTF8StringEncoding];
    NSColor *color = [stroke.ink.color colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    NSBezierPath *mask = stroke.mask;
    NSUInteger elements = mask.elementCount;
    if (!type.length || type.length > 1024 || !color || elements > maxControlPoints ||
        stroke.path.count > maxControlPoints) return NO;
    NSUInteger estimated = 108 + type.length + elements * 52 + stroke.path.count * 80;
    if (estimated > maxArchiveBytes - out.length) return NO;
    writeWord(out, type.length, 4);
    [out appendData:type];
    CGFloat rgba[4];
    [color getRed:&rgba[0] green:&rgba[1] blue:&rgba[2] alpha:&rgba[3]];
    for (unsigned i = 0; i < 4; i++) {
        if (!isfinite(rgba[i])) return NO;
        writeDouble(out, rgba[i]);
    }
    CGAffineTransform t = stroke.transform;
    const double affine[] = {t.a,t.b,t.c,t.d,t.tx,t.ty};
    for (unsigned i = 0; i < 6; i++) writeDouble(out, affine[i]);
    writeWord(out, stroke.randomSeed, 4);
    writeDouble(out, stroke.path.creationDate.timeIntervalSinceReferenceDate);
    // Zero means no mask. One plus the element count also preserves an empty mask.
    writeWord(out, mask ? elements + 1 : 0, 4);
    if (mask) {
        writeWord(out, mask.windingRule, 4);
        for (NSUInteger i = 0; i < elements; i++) {
            CGPoint points[3];
            NSBezierPathElement element = [mask elementAtIndex:i associatedPoints:points];
            writeWord(out, element, 4);
            for (NSUInteger j = 0; j < pathPointCount(element); j++) {
                if (!finitePoint(points[j])) return NO;
                writeDouble(out, points[j].x); writeDouble(out, points[j].y);
            }
        }
    }
    writeWord(out, stroke.path.count, 4);
    for (PKStrokePoint *point in stroke.path)
        for (unsigned i = 0; i < SampleCount; i++) writeDouble(out, point->_sample.v[i]);
    return YES;
}

static BOOL readMask(ArchiveReader *r, NSBezierPath **mask) {
    uint64_t count, winding;
    if (!readWord(r, &count, 4) || count > maxControlPoints + 1) return NO;
    if (!count) { *mask = nil; return YES; }
    if (!readWord(r, &winding, 4) || winding > NSEvenOddWindingRule) return NO;
    NSBezierPath *path = [NSBezierPath bezierPath];
    path.windingRule = (NSWindingRule)winding;
    BOOL hasSubpath = NO;
    for (NSUInteger i = 1; i < count; i++) {
        uint64_t element;
        CGPoint p[3];
        if (!readWord(r, &element, 4) || element > NSClosePathBezierPathElement ||
            (!hasSubpath && element != NSMoveToBezierPathElement)) return NO;
        for (NSUInteger j = 0; j < pathPointCount((NSBezierPathElement)element); j++)
            if (!readDouble(r, &p[j].x) || !readDouble(r, &p[j].y)) return NO;
        switch (element) {
            case NSMoveToBezierPathElement: [path moveToPoint:p[0]]; hasSubpath = YES; break;
            case NSLineToBezierPathElement: [path lineToPoint:p[0]]; break;
            case NSCurveToBezierPathElement: [path curveToPoint:p[2] controlPoint1:p[0] controlPoint2:p[1]]; break;
            case NSClosePathBezierPathElement: [path closePath]; break;
        }
    }
    *mask = path;
    return YES;
}

static PKStroke *readStroke(ArchiveReader *r) {
    uint64_t length, seed, count;
    uint8_t text[1024];
    if (!readWord(r, &length, 4) || !length || length > sizeof(text) || !readBytes(r, text, length)) return nil;
    NSString *type = [[[NSString alloc] initWithBytes:text length:length encoding:NSUTF8StringEncoding] autorelease];
    double rgba[4], affine[6], time;
    for (unsigned i = 0; i < 4; i++) if (!readDouble(r, &rgba[i])) return nil;
    for (unsigned i = 0; i < 6; i++) if (!readDouble(r, &affine[i])) return nil;
    if (!type || !readWord(r, &seed, 4) || !readDouble(r, &time)) return nil;
    NSBezierPath *mask;
    if (!readMask(r, &mask) || !readWord(r, &count, 4) || count > maxControlPoints ||
        count > (r->length - r->offset) / 80) return nil;
    NSMutableArray *points = [NSMutableArray arrayWithCapacity:count];
    for (NSUInteger i = 0; i < count; i++) {
        PKSample point;
        for (unsigned j = 0; j < SampleCount; j++) if (!readDouble(r, &point.v[j])) return nil;
        PKStrokePoint *value = pointFromSample(point);
        if (!value) return nil;
        [points addObject:value];
    }
    NSColor *color = [NSColor colorWithSRGBRed:rgba[0] green:rgba[1] blue:rgba[2] alpha:rgba[3]];
    PKInk *ink = [[[PKInk alloc] initWithInkType:type color:color] autorelease];
    PKStrokePath *path = [[[PKStrokePath alloc] initWithControlPoints:points
        creationDate:[NSDate dateWithTimeIntervalSinceReferenceDate:time]] autorelease];
    CGAffineTransform t = CGAffineTransformMake(affine[0],affine[1],affine[2],affine[3],affine[4],affine[5]);
    return [[[PKStroke alloc] initWithInk:ink strokePath:path transform:t mask:mask randomSeed:(uint32_t)seed] autorelease];
}

@implementation PKDrawing {
    NSArray<PKStroke *> *_strokes;
    CGRect _bounds;
}
@synthesize strokes = _strokes, bounds = _bounds;

- (instancetype)init { return [self initWithStrokes:@[]]; }

- (instancetype)initWithStrokes:(NSArray<PKStroke *> *)strokes {
    if (!(self = [super init])) return nil;
    if (![strokes isKindOfClass:NSArray.class]) { [self release]; return nil; }
    _strokes = [strokes copy];
    _bounds = CGRectNull;
    for (PKStroke *stroke in _strokes) {
        if (![stroke isKindOfClass:PKStroke.class]) { [self release]; return nil; }
        CGRect rect = stroke.renderBounds;
        if (!CGRectIsNull(rect)) _bounds = CGRectIsNull(_bounds) ? rect : NSUnionRect(_bounds, rect);
    }
    return self;
}

- (instancetype)initWithData:(NSData *)data error:(NSError **)error {
    if ([data isKindOfClass:NSData.class] && data.length <= maxArchiveBytes) {
        ArchiveReader reader = {data.bytes, data.length, 0};
        uint8_t magic[sizeof(archiveMagic)];
        uint64_t count;
        if (readBytes(&reader, magic, sizeof(magic)) && !memcmp(magic, archiveMagic, sizeof(magic)) &&
            readWord(&reader, &count, 4) && count <= maxControlPoints) {
            NSMutableArray *strokes = [NSMutableArray arrayWithCapacity:count];
            for (NSUInteger i = 0; i < count; i++) {
                @autoreleasepool {
                    PKStroke *stroke = readStroke(&reader);
                    if (!stroke) break;
                    [strokes addObject:stroke];
                }
            }
            if (strokes.count == count && reader.offset == reader.length)
                return [self initWithStrokes:strokes];
        }
    }
    if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:259
        userInfo:@{NSLocalizedDescriptionKey:@"Invalid or unsupported PencilKit drawing data (expected Mine MINEPKD1)."}];
    [self release];
    return nil;
}

- (NSData *)dataRepresentation {
    if (_strokes.count > maxControlPoints) return nil;
    NSMutableData *data = [NSMutableData data];
    [data appendBytes:archiveMagic length:sizeof(archiveMagic)];
    writeWord(data, _strokes.count, 4);
    for (PKStroke *stroke in _strokes) if (!writeStroke(data, stroke)) return nil;
    return [[data copy] autorelease];
}

+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)coder {
    NSData *data = self.dataRepresentation;
    if (!data) invalidArgument(@"Cannot encode PencilKit drawing");
    [coder encodeObject:data forKey:@"MineDrawingV1"];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    return [self initWithData:[coder decodeObjectOfClass:NSData.class forKey:@"MineDrawingV1"] error:NULL];
}
- (id)copyWithZone:(NSZone *)zone { return [self retain]; }

- (PKDrawing *)drawingByApplyingTransform:(CGAffineTransform)transform {
    if (!finiteTransform(transform)) return nil;
    NSMutableArray *strokes = [NSMutableArray arrayWithCapacity:_strokes.count];
    for (PKStroke *stroke in _strokes) {
        PKStroke *copy = [[[PKStroke alloc] initWithInk:stroke.ink strokePath:stroke.path
            transform:CGAffineTransformConcat(stroke.transform, transform) mask:stroke.mask randomSeed:stroke.randomSeed] autorelease];
        if (!copy) return nil;
        [strokes addObject:copy];
    }
    return [[[PKDrawing alloc] initWithStrokes:strokes] autorelease];
}

- (PKDrawing *)drawingByAppendingStrokes:(NSArray<PKStroke *> *)strokes {
    if (![strokes isKindOfClass:NSArray.class]) return nil;
    return [[[PKDrawing alloc] initWithStrokes:[_strokes arrayByAddingObjectsFromArray:strokes]] autorelease];
}

- (PKDrawing *)drawingByAppendingDrawing:(PKDrawing *)drawing {
    return [self drawingByAppendingStrokes:drawing.strokes];
}

- (NSImage *)imageFromRect:(CGRect)rect scale:(CGFloat)scale {
    if (!finitePoint(rect.origin) || !isfinite(scale) || scale <= 0 ||
        rect.size.width <= 0 || rect.size.height <= 0) return nil;
    double w = ceil(rect.size.width * scale), h = ceil(rect.size.height * scale);
    if (!isfinite(w) || !isfinite(h) || w > 8192 || h > 8192 || w*h > 16777216) return nil;
    NSImage *image = [[[NSImage alloc] initWithSize:NSMakeSize(w, h)] autorelease];
    [image lockFocus];
    @try {
        NSAffineTransform *transform = [NSAffineTransform transform];
        transform.transformStruct = (NSAffineTransformStruct){scale,0,0,-scale,
            -rect.origin.x * scale,h + rect.origin.y * scale};
        [transform concat];
        for (PKStroke *stroke in _strokes)
            if (CGRectIntersectsRect(rect, stroke.renderBounds)) {
                @autoreleasepool { [stroke drawInCurrentContext]; }
            }
    } @finally { [image unlockFocus]; }
    image.size = rect.size;
    return image;
}

- (void)dealloc { [_strokes release]; [super dealloc]; }
@end
