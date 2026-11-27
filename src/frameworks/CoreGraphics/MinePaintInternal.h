/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreGraphics/CoreGraphics.h>

typedef struct {
    CGRect bounds;
    CGAffineTransform transform;
    CGFloat xStep, yStep;
    bool colored;
    void *info;
    CGPatternDrawPatternCallback draw;
} MinePatternCell;

typedef struct {
    CGFloat location;
    double rgb[3], alpha;
} MineGradientStop;

#ifdef __cplusplus
extern "C" {
#endif
bool mine_cgpattern_cell(CGPatternRef, MinePatternCell *);
const MineGradientStop *mine_cggradient_stops(CGGradientRef, size_t *, CGColorSpaceRef *);
#ifdef __cplusplus
}
#endif
