/* SPDX-License-Identifier: MIT */
#import <Foundation/NSGeometry.h>
#import <Foundation/NSString.h>
#include <stdlib.h>
const NSEdgeInsets NSEdgeInsetsZero = {0, 0, 0, 0};
BOOL NSEdgeInsetsEqual(NSEdgeInsets a, NSEdgeInsets b) {
    return a.top == b.top && a.left == b.left && a.bottom == b.bottom && a.right == b.right;
}
#import <Foundation/NSRange.h>
const NSPoint NSZeroPoint = {0, 0};
const NSSize NSZeroSize = {0, 0};
const NSRect NSZeroRect = {{0, 0}, {0, 0}};
BOOL NSEqualPoints(NSPoint a, NSPoint b) {
    return a.x == b.x && a.y == b.y;
}
BOOL NSEqualSizes(NSSize a, NSSize b) {
    return a.width == b.width && a.height == b.height;
}
BOOL NSEqualRects(NSRect a, NSRect b) {
    return NSEqualPoints(a.origin, b.origin) && NSEqualSizes(a.size, b.size);
}
BOOL NSIsEmptyRect(NSRect r) {
    return NSWidth(r) <= 0 || NSHeight(r) <= 0;
}
BOOL NSMouseInRect(NSPoint p, NSRect r, BOOL flipped) {
    return p.x >= NSMinX(r) && p.x < NSMaxX(r) &&
           (flipped ? (p.y >= NSMinY(r) && p.y < NSMaxY(r))
                    : (p.y > NSMinY(r) && p.y <= NSMaxY(r)));
}
BOOL NSPointInRect(NSPoint p, NSRect r) {
    return NSMouseInRect(p, r, YES);
}
BOOL NSContainsRect(NSRect a, NSRect b) {
    return !NSIsEmptyRect(b) && NSMinX(a) <= NSMinX(b) && NSMinY(a) <= NSMinY(b) &&
           NSMaxX(a) >= NSMaxX(b) && NSMaxY(a) >= NSMaxY(b);
}
static CGFloat larger(CGFloat a, CGFloat b) {
    return a > b ? a : b;
}
static CGFloat smaller(CGFloat a, CGFloat b) {
    return a < b ? a : b;
}
NSRect NSIntersectionRect(NSRect a, NSRect b) {
    CGFloat x = larger(NSMinX(a), NSMinX(b)), y = larger(NSMinY(a), NSMinY(b));
    CGFloat w = smaller(NSMaxX(a), NSMaxX(b)) - x, h = smaller(NSMaxY(a), NSMaxY(b)) - y;
    return w > 0 && h > 0 ? NSMakeRect(x, y, w, h) : NSZeroRect;
}
BOOL NSIntersectsRect(NSRect a, NSRect b) {
    return !NSIsEmptyRect(NSIntersectionRect(a, b));
}
NSRect NSUnionRect(NSRect a, NSRect b) {
    if (NSIsEmptyRect(a))
        return NSIsEmptyRect(b) ? NSZeroRect : b;
    if (NSIsEmptyRect(b))
        return a;
    CGFloat x = smaller(NSMinX(a), NSMinX(b)), y = smaller(NSMinY(a), NSMinY(b));
    return NSMakeRect(x, y, larger(NSMaxX(a), NSMaxX(b)) - x, larger(NSMaxY(a), NSMaxY(b)) - y);
}
NSRect NSOffsetRect(NSRect r, CGFloat dx, CGFloat dy) {
    r.origin.x += dx;
    r.origin.y += dy;
    return r;
}
NSRect NSInsetRect(NSRect r, CGFloat dx, CGFloat dy) {
    return NSMakeRect(NSMinX(r) + dx, NSMinY(r) + dy, NSWidth(r) - 2 * dx, NSHeight(r) - 2 * dy);
}
NSRect NSIntegralRect(NSRect rect) {
    return NSIsEmptyRect(rect) ? NSZeroRect : NSIntegralRectWithOptions(rect, NSAlignAllEdgesOutward);
}
void NSDivideRect(NSRect rect, NSRect *slice, NSRect *remainder, CGFloat amount, NSRectEdge edge) {
    NSRect head = NSZeroRect, tail = NSZeroRect;
    if (!NSIsEmptyRect(rect) && edge <= NSMaxYEdge) {
        BOOL horizontal = edge == NSMinXEdge || edge == NSMaxXEdge;
        CGFloat extent = horizontal ? NSWidth(rect) : NSHeight(rect);
        CGFloat taken = smaller(extent, larger(0, amount));
        head = tail = rect;
        if (horizontal) {
            head.size.width = taken;
            tail.size.width = extent - taken;
            if (edge == NSMinXEdge) tail.origin.x += taken;
            else head.origin.x += tail.size.width;
        } else {
            head.size.height = taken;
            tail.size.height = extent - taken;
            if (edge == NSMinYEdge) tail.origin.y += taken;
            else head.origin.y += tail.size.height;
        }
    }
    if (slice) *slice = head;
    if (remainder) *remainder = tail;
}
NSRange NSUnionRange(NSRange a, NSRange b) {
    NSUInteger start = a.location < b.location ? a.location : b.location;
    NSUInteger ea = NSMaxRange(a), eb = NSMaxRange(b);
    return NSMakeRange(start, (ea > eb ? ea : eb) - start);
}
NSRange NSIntersectionRange(NSRange a, NSRange b) {
    NSUInteger start = a.location > b.location ? a.location : b.location;
    NSUInteger ea = NSMaxRange(a), eb = NSMaxRange(b), end = ea < eb ? ea : eb;
    return end > start ? NSMakeRange(start, end - start) : NSMakeRange(0, 0);
}
NSString *NSStringFromPoint(NSPoint p) {
    return [NSString stringWithFormat:@"{%.17g, %.17g}",p.x,p.y];
}
NSString *NSStringFromSize(NSSize s) {
    return [NSString stringWithFormat:@"{%.17g, %.17g}",s.width,s.height];
}
NSString *NSStringFromRect(NSRect r) {
    return [NSString stringWithFormat:@"{{%.17g, %.17g}, {%.17g, %.17g}}",r.origin.x,r.origin.y,r.size.width,r.size.height];
}
static BOOL digit(char c) { return c>='0' && c<='9'; }
static void scanGeometry(NSString *string,double *values,unsigned count) {
    const char *p=string.UTF8String;
    for(unsigned i=0;p && *p && i<count;) {
        if(digit(*p) || *p=='+' || *p=='-' || *p=='.') {
            char *end;double value=strtod(p,&end);
            if(end!=p){values[i++]=value;p=end;continue;}
        }
        ++p;
    }
}
NSPoint NSPointFromString(NSString *s) {
    double v[2]={0};scanGeometry(s,v,2);return NSMakePoint(v[0],v[1]);
}
NSSize NSSizeFromString(NSString *s) {
    double v[2]={0};scanGeometry(s,v,2);return NSMakeSize(v[0],v[1]);
}
NSRect NSRectFromString(NSString *s) {
    double v[4]={0};scanGeometry(s,v,4);return NSMakeRect(v[0],v[1],v[2],v[3]);
}
NSString *NSStringFromRange(NSRange range) {
    return [NSString stringWithFormat:@"{%lu, %lu}",(unsigned long)range.location,(unsigned long)range.length];
}
NSRange NSRangeFromString(NSString *s) {
    NSUInteger values[2]={0};const char *p=s.UTF8String;
    for(unsigned i=0;p && *p && i<2;) {
        if(digit(*p) || ((*p=='+' || *p=='-') && digit(p[1]))) {
            char *end;values[i++]=strtoull(p,&end,10);p=end;
        } else ++p;
    }
    return NSMakeRange(values[0],values[1]);
}
