/* SPDX-License-Identifier: MIT -- curve mathematics shared with AppKit paths. */
#pragma once
#include <CoreGraphics/CGAffineTransform.h>
#include <math.h>
#define MINE_PATH_CIRCLE_KAPPA 0.5522847498307933984
static inline CGPoint mine_path_cubic(CGPoint a,CGPoint b,CGPoint c,CGPoint d,double t) {
    double u=1-t;
    return (CGPoint){u*u*u*a.x+3*u*u*t*b.x+3*u*t*t*c.x+t*t*t*d.x,
                     u*u*u*a.y+3*u*u*t*b.y+3*u*t*t*c.y+t*t*t*d.y};
}
/* Return derivative roots strictly inside the segment. Endpoints are included
 * by the caller. Quadratics use the same routine after exact cubic elevation. */
static inline unsigned mine_path_cubic_extrema(double p0,double p1,double p2,double p3,double roots[2]) {
    double a=-p0+3*p1-3*p2+p3,b=2*(p0-2*p1+p2),c=p1-p0;
    unsigned n=0;
    if(a==0) { if(b!=0) { double t=-c/b;if(t>0&&t<1)roots[n++]=t; }return n; }
    double disc=b*b-4*a*c;if(disc<0)return 0;
    double root=sqrt(disc),t=(-b-root)/(2*a);
    if(t>0&&t<1)roots[n++]=t;
    t=(-b+root)/(2*a);if(t>0&&t<1&&(n==0||t!=roots[0]))roots[n++]=t;
    return n;
}
static inline void mine_path_arc_segment(CGPoint start,CGPoint center,double rx,double ry,
                                         double angle,double delta,CGPoint points[3]) {
    double end=angle+delta,k=(4.0/3.0)*tan(delta/4);
    points[2]=(CGPoint){center.x+rx*cos(end),center.y+ry*sin(end)};
    points[0]=(CGPoint){start.x-rx*k*sin(angle),start.y+ry*k*cos(angle)};
    points[1]=(CGPoint){points[2].x+rx*k*sin(end),points[2].y-ry*k*cos(end)};
}
