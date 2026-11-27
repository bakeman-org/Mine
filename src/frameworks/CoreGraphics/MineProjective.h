/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreGraphics/CoreGraphics.h>

typedef struct { double v[3][3]; } MineProjective;

static inline MineProjective mineProjectiveMultiply(MineProjective a,MineProjective b) {
    MineProjective result={0};
    for (unsigned r=0;r<3;++r)
        for (unsigned c=0;c<3;++c)
            for (unsigned k=0;k<3;++k) result.v[r][c]+=a.v[r][k]*b.v[k][c];
    return result;
}

static inline MineProjective mineProjectiveFromAffine(CGAffineTransform t) {
    return (MineProjective){{{t.a,t.c,t.tx},{t.b,t.d,t.ty},{0,0,1}}};
}

static inline bool mineProjectiveInvert(MineProjective matrix,MineProjective *result) {
    const double (*m)[3]=matrix.v;
    MineProjective inverse={{{m[1][1]*m[2][2]-m[1][2]*m[2][1],m[0][2]*m[2][1]-m[0][1]*m[2][2],m[0][1]*m[1][2]-m[0][2]*m[1][1]},
        {m[1][2]*m[2][0]-m[1][0]*m[2][2],m[0][0]*m[2][2]-m[0][2]*m[2][0],m[0][2]*m[1][0]-m[0][0]*m[1][2]},
        {m[1][0]*m[2][1]-m[1][1]*m[2][0],m[0][1]*m[2][0]-m[0][0]*m[2][1],m[0][0]*m[1][1]-m[0][1]*m[1][0]}}};
    double det=m[0][0]*inverse.v[0][0]+m[0][1]*inverse.v[1][0]+m[0][2]*inverse.v[2][0];
    if (!isfinite(det) || fabs(det)<1e-15) return false;
    for (unsigned row=0;row<3;++row)
        for (unsigned column=0;column<3;++column) inverse.v[row][column]/=det;
    *result=inverse;
    return true;
}

static inline bool mineProjectivePoint(MineProjective matrix,double *x,double *y) {
    const double (*m)[3]=matrix.v;
    double scale=m[2][0]*(*x)+m[2][1]*(*y)+m[2][2];
    if (!isfinite(scale) || fabs(scale)<1e-15) return false;
    double px=(m[0][0]*(*x)+m[0][1]*(*y)+m[0][2])/scale;
    double py=(m[1][0]*(*x)+m[1][1]*(*y)+m[1][2])/scale;
    if (!isfinite(px) || !isfinite(py)) return false;
    *x=px;*y=py;
    return true;
}

/* Corners correspond to (0,0), (1,0), (1,1), (0,1). */
static inline bool mineProjectiveUnitToQuad(CGPoint first,CGPoint second,CGPoint third,CGPoint fourth,
                                            MineProjective *matrix) {
    double dx=first.x-second.x+third.x-fourth.x;
    double dy=first.y-second.y+third.y-fourth.y;
    double g=0,h=0;
    if (fabs(dx)+fabs(dy)>1e-12) {
        double ax=second.x-third.x,ay=second.y-third.y;
        double bx=fourth.x-third.x,by=fourth.y-third.y;
        double det=ax*by-bx*ay;
        if (!isfinite(det) || fabs(det)<1e-15) return false;
        g=(dx*by-bx*dy)/det;h=(ax*dy-dx*ay)/det;
    }
    if (!isfinite(g) || !isfinite(h) || 1+g<=0 || 1+h<=0 || 1+g+h<=0) return false;
    *matrix=(MineProjective){{{second.x-first.x+g*second.x,fourth.x-first.x+h*fourth.x,first.x},
        {second.y-first.y+g*second.y,fourth.y-first.y+h*fourth.y,first.y},{g,h,1}}};
    return true;
}
