/* SPDX-License-Identifier: MIT */
#pragma once
#include <Foundation/NSObjCRuntime.h>
/* The LP64 AppKit ABI aliases the CoreGraphics structures, including their type encodings. */
typedef double CGFloat;
typedef struct CGPoint {
    CGFloat x, y;
} CGPoint, NSPoint;
typedef struct CGSize {
    CGFloat width, height;
} CGSize, NSSize;
typedef struct CGRect {
    CGPoint origin;
    CGSize size;
} CGRect, NSRect;
typedef NSPoint *NSPointPointer;
typedef NSSize *NSSizePointer;
typedef NSRect *NSRectPointer;
typedef enum __attribute__((enum_extensibility(closed))) NSRectEdge : NSUInteger {
    NSRectEdgeMinX = 0, NSRectEdgeMinY = 1, NSRectEdgeMaxX = 2, NSRectEdgeMaxY = 3,
    NSMinXEdge = NSRectEdgeMinX, NSMinYEdge = NSRectEdgeMinY,
    NSMaxXEdge = NSRectEdgeMaxX, NSMaxYEdge = NSRectEdgeMaxY
} NSRectEdge;
typedef NSUInteger NSAlignmentOptions;
enum {
    NSAlignMinXInward=1UL<<0,NSAlignMinYInward=1UL<<1,NSAlignMaxXInward=1UL<<2,NSAlignMaxYInward=1UL<<3,
    NSAlignWidthInward=1UL<<4,NSAlignHeightInward=1UL<<5,
    NSAlignMinXOutward=1UL<<8,NSAlignMinYOutward=1UL<<9,NSAlignMaxXOutward=1UL<<10,NSAlignMaxYOutward=1UL<<11,
    NSAlignWidthOutward=1UL<<12,NSAlignHeightOutward=1UL<<13,
    NSAlignMinXNearest=1UL<<16,NSAlignMinYNearest=1UL<<17,NSAlignMaxXNearest=1UL<<18,NSAlignMaxYNearest=1UL<<19,
    NSAlignWidthNearest=1UL<<20,NSAlignHeightNearest=1UL<<21,
    NSAlignAllEdgesInward=0xF,NSAlignAllEdgesOutward=0xF00,NSAlignAllEdgesNearest=0xF0000
};
typedef struct NSEdgeInsets {
    CGFloat top, left, bottom, right;
} NSEdgeInsets;
static inline NSEdgeInsets NSEdgeInsetsMake(CGFloat top, CGFloat left, CGFloat bottom,
                                            CGFloat right) {
    NSEdgeInsets result = {top, left, bottom, right};
    return result;
}
FOUNDATION_EXPORT const NSEdgeInsets NSEdgeInsetsZero;
FOUNDATION_EXPORT BOOL NSEdgeInsetsEqual(NSEdgeInsets a, NSEdgeInsets b);
FOUNDATION_EXPORT const NSPoint NSZeroPoint;
FOUNDATION_EXPORT const NSSize NSZeroSize;
FOUNDATION_EXPORT const NSRect NSZeroRect;
static inline NSPoint NSMakePoint(CGFloat x, CGFloat y) {
    NSPoint p = {x, y};
    return p;
}
static inline NSSize NSMakeSize(CGFloat w, CGFloat h) {
    NSSize s = {w, h};
    return s;
}
static inline NSRect NSMakeRect(CGFloat x, CGFloat y, CGFloat w, CGFloat h) {
    NSRect r = {{x, y}, {w, h}};
    return r;
}
static inline CGFloat NSMinX(NSRect r) {
    return r.origin.x;
}
static inline CGFloat NSMinY(NSRect r) {
    return r.origin.y;
}
static inline CGFloat NSMaxX(NSRect r) {
    return r.origin.x + r.size.width;
}
static inline CGFloat NSMaxY(NSRect r) {
    return r.origin.y + r.size.height;
}
static inline CGFloat NSWidth(NSRect r) {
    return r.size.width;
}
static inline CGFloat NSHeight(NSRect r) {
    return r.size.height;
}
static inline CGFloat NSMidX(NSRect r) {
    return r.origin.x + r.size.width / 2;
}
static inline CGFloat NSMidY(NSRect r) {
    return r.origin.y + r.size.height / 2;
}
FOUNDATION_EXPORT BOOL NSEqualPoints(NSPoint a, NSPoint b);
FOUNDATION_EXPORT BOOL NSEqualSizes(NSSize a, NSSize b);
FOUNDATION_EXPORT BOOL NSEqualRects(NSRect a, NSRect b);
FOUNDATION_EXPORT BOOL NSIsEmptyRect(NSRect r);
FOUNDATION_EXPORT BOOL NSPointInRect(NSPoint point, NSRect rect);
FOUNDATION_EXPORT BOOL NSMouseInRect(NSPoint point, NSRect rect, BOOL flipped);
FOUNDATION_EXPORT BOOL NSContainsRect(NSRect outer, NSRect inner);
FOUNDATION_EXPORT BOOL NSIntersectsRect(NSRect a, NSRect b);
FOUNDATION_EXPORT NSRect NSIntersectionRect(NSRect a, NSRect b);
FOUNDATION_EXPORT NSRect NSUnionRect(NSRect a, NSRect b);
FOUNDATION_EXPORT NSRect NSOffsetRect(NSRect r, CGFloat dx, CGFloat dy);
FOUNDATION_EXPORT NSRect NSInsetRect(NSRect r, CGFloat dx, CGFloat dy);
FOUNDATION_EXPORT NSRect NSIntegralRect(NSRect rect);
FOUNDATION_EXPORT void NSDivideRect(NSRect rect, NSRect *slice, NSRect *remainder, CGFloat amount, NSRectEdge edge);
FOUNDATION_EXPORT NSRect NSIntegralRectWithOptions(NSRect rect, NSAlignmentOptions options);
#ifdef __OBJC__
@class NSString;
FOUNDATION_EXPORT NSString *NSStringFromPoint(NSPoint point);
FOUNDATION_EXPORT NSString *NSStringFromSize(NSSize size);
FOUNDATION_EXPORT NSString *NSStringFromRect(NSRect rect);
FOUNDATION_EXPORT NSPoint NSPointFromString(NSString *string);
FOUNDATION_EXPORT NSSize NSSizeFromString(NSString *string);
FOUNDATION_EXPORT NSRect NSRectFromString(NSString *string);
#endif
