/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

@class NSColor, NSImage, NSBezierPath;
@class PKStroke, PKStrokePoint;
typedef NSString *PKInkType;
FOUNDATION_EXPORT PKInkType const PKInkTypePen, PKInkTypePencil, PKInkTypeMarker, PKInkTypeWatercolor;

@interface PKInk : NSObject <NSCopying>
- (instancetype)initWithInkType:(PKInkType)type color:(NSColor *)color;
@property(readonly, copy) PKInkType inkType;
@property(readonly, retain) NSColor *color;
@end

@interface PKStrokePoint : NSObject <NSCopying>
- (instancetype)initWithLocation:(CGPoint)location timeOffset:(NSTimeInterval)timeOffset
    size:(CGSize)size opacity:(CGFloat)opacity force:(CGFloat)force azimuth:(CGFloat)azimuth
    altitude:(CGFloat)altitude;
- (instancetype)initWithLocation:(CGPoint)location timeOffset:(NSTimeInterval)timeOffset
    size:(CGSize)size opacity:(CGFloat)opacity force:(CGFloat)force azimuth:(CGFloat)azimuth
    altitude:(CGFloat)altitude secondaryScale:(CGFloat)secondaryScale;
@property(readonly) CGPoint location;
@property(readonly) NSTimeInterval timeOffset;
@property(readonly) CGSize size;
@property(readonly) CGFloat opacity, force, azimuth, altitude, secondaryScale;
@end

@interface PKFloatRange : NSObject <NSCopying>
- (instancetype)initWithLowerBound:(CGFloat)lowerBound upperBound:(CGFloat)upperBound;
@property(readonly) CGFloat lowerBound, upperBound;
@end

typedef void (^PKStrokePointEnumerator)(PKStrokePoint *point, BOOL *stop);
@interface PKStrokePath : NSObject <NSCopying, NSFastEnumeration>
- (instancetype)initWithControlPoints:(NSArray<PKStrokePoint *> *)points creationDate:(NSDate *)date;
@property(readonly) NSUInteger count;
@property(readonly, copy) NSDate *creationDate;
- (PKStrokePoint *)pointAtIndex:(NSUInteger)index;
- (PKStrokePoint *)objectAtIndexedSubscript:(NSUInteger)index;
- (CGPoint)interpolatedLocationAt:(CGFloat)parameter;
- (PKStrokePoint *)interpolatedPointAt:(CGFloat)parameter;
- (CGFloat)parametricValue:(CGFloat)parameter offsetByDistance:(CGFloat)distance;
- (CGFloat)parametricValue:(CGFloat)parameter offsetByTime:(NSTimeInterval)time;
- (void)enumerateInterpolatedPointsInRange:(PKFloatRange *)range strideByDistance:(CGFloat)step
    usingBlock:(PKStrokePointEnumerator)block;
- (void)enumerateInterpolatedPointsInRange:(PKFloatRange *)range strideByTime:(NSTimeInterval)step
    usingBlock:(PKStrokePointEnumerator)block;
- (void)enumerateInterpolatedPointsInRange:(PKFloatRange *)range strideByParametricStep:(CGFloat)step
    usingBlock:(PKStrokePointEnumerator)block;
@end

@interface PKStroke : NSObject <NSCopying>
- (instancetype)initWithInk:(PKInk *)ink strokePath:(PKStrokePath *)path
    transform:(CGAffineTransform)transform mask:(NSBezierPath *)mask;
- (instancetype)initWithInk:(PKInk *)ink strokePath:(PKStrokePath *)path
    transform:(CGAffineTransform)transform mask:(NSBezierPath *)mask randomSeed:(uint32_t)randomSeed;
@property(readonly, retain) PKInk *ink;
@property(readonly, retain) PKStrokePath *path;
@property(readonly) CGAffineTransform transform;
@property(readonly, copy) NSBezierPath *mask;
@property(readonly) uint32_t randomSeed;
@property(readonly) CGRect renderBounds;
@end

@interface PKDrawing : NSObject <NSCopying, NSSecureCoding>
- (instancetype)initWithStrokes:(NSArray<PKStroke *> *)strokes;
- (instancetype)initWithData:(NSData *)data error:(NSError **)error;
@property(readonly, copy) NSArray<PKStroke *> *strokes;
@property(readonly) CGRect bounds;
- (NSData *)dataRepresentation;
- (NSImage *)imageFromRect:(CGRect)rect scale:(CGFloat)scale;
- (PKDrawing *)drawingByApplyingTransform:(CGAffineTransform)transform;
- (PKDrawing *)drawingByAppendingStrokes:(NSArray<PKStroke *> *)strokes;
- (PKDrawing *)drawingByAppendingDrawing:(PKDrawing *)drawing;
@end
