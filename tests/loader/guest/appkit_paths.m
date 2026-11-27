/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
#include <math.h>
static BOOL near(double a, double b) {
    return fabs(a - b) < 1e-8;
}
int main(void) {
    @autoreleasepool {
        NSBezierPath *s = [NSBezierPath bezierPath];
        [s moveToPoint:NSZeroPoint];
        [s curveToPoint:NSMakePoint(40, 0)
            controlPoint1:NSMakePoint(0, 40)
            controlPoint2:NSMakePoint(40, 40)];
        CHECK(near(NSMaxY(s.bounds), 30) && near(NSMaxY(s.controlPointBounds), 40) &&
              s.elementCount == 2);
        NSPoint p[3];
        CHECK([s elementAtIndex:1 associatedPoints:p] == NSCurveToBezierPathElement &&
              NSEqualPoints(p[2], NSMakePoint(40, 0)));
        s.flatness = .1;
        NSBezierPath *flat = s.bezierPathByFlatteningPath;
        CHECK(flat.elementCount > 6 && [flat elementAtIndex:1] == NSLineToBezierPathElement);
        NSBezierPath *hole = [NSBezierPath bezierPathWithRoundedRect:NSMakeRect(0, 0, 80, 50)
                                                             xRadius:7
                                                             yRadius:7];
        [hole appendBezierPathWithOvalInRect:NSMakeRect(25, 10, 30, 30)];
        CHECK([hole containsPoint:NSMakePoint(40, 25)]);
        hole.windingRule = NSEvenOddWindingRule;
        CHECK(![hole containsPoint:NSMakePoint(40, 25)] &&
              [hole containsPoint:NSMakePoint(10, 10)] &&
              ![hole containsPoint:NSMakePoint(.2, .2)]);
        NSAffineTransform *t = [NSAffineTransform transform];
        [t translateXBy:7 yBy:3];
        [t scaleXBy:2 yBy:4];
        CHECK(NSEqualPoints([t transformPoint:NSMakePoint(2, 3)], NSMakePoint(11, 15)));
        NSAffineTransform *inverse = [t copy];
        [inverse invert];
        CHECK(NSEqualPoints([inverse transformPoint:[t transformPoint:NSMakePoint(2, 3)]],
                            NSMakePoint(2, 3)));
        NSBezierPath *transformed = [t transformBezierPath:s];
        CHECK(near(NSMaxY(transformed.bounds), 123) && near(NSMaxY(s.bounds), 30));
        CGFloat pattern[] = {4, 2, 3}, got[3], phase;
        NSInteger n;
        [s setLineDash:pattern count:3 phase:-2];
        [[s copy] getLineDash:got count:&n phase:&phase];
        CHECK(n == 3 && got[2] == 3 && phase == -2);
        [flat appendBezierPath:flat];
        CHECK(flat.elementCount > 12);
        NSBezierPath *arc=[NSBezierPath bezierPath];
        [arc appendBezierPathWithArcWithCenter:NSMakePoint(10,20) radius:5 startAngle:0 endAngle:90];
        CHECK(arc.elementCount==2 && near(arc.currentPoint.x,10) && near(arc.currentPoint.y,25));
        CHECK(near(NSMinX(arc.bounds),10) && near(NSMaxX(arc.bounds),15) && near(NSMinY(arc.bounds),20) && near(NSMaxY(arc.bounds),25));
        [arc appendBezierPathWithArcWithCenter:NSMakePoint(10,20) radius:5 startAngle:90 endAngle:-90 clockwise:YES];
        CHECK(arc.elementCount==4 && near(arc.currentPoint.x,10) && near(arc.currentPoint.y,15));
        [arc removeAllPoints];[arc moveToPoint:NSZeroPoint];
        [arc appendBezierPathWithArcWithCenter:NSMakePoint(10,20) radius:5 startAngle:0 endAngle:360];
        CHECK(arc.elementCount==6 && [arc elementAtIndex:1]==NSLineToBezierPathElement);
        CHECK(near(NSMinX(arc.bounds),0) && near(NSMaxX(arc.bounds),15) && near(NSMaxY(arc.bounds),25));
    }
    puts("appkit-paths:cubic extrema affine inversion flatten winding dashed path copying");
    return 0;
}
