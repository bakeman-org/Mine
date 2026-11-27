/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreGraphics/CGContext.h>
#include <CoreServices/IconsCore.h>

typedef int16_t IconAlignmentType, IconTransformType;
typedef uint32_t PlotIconRefFlags;
typedef struct RGBColor {
    uint16_t red, green, blue;
} RGBColor;
enum { kAlignNone = 0, kTransformNone = 0, kPlotIconRefNormalFlags = 0 };

CF_EXTERN_C_BEGIN
OSStatus PlotIconRefInContext(CGContextRef context, const CGRect *rect, IconAlignmentType alignment,
    IconTransformType transform, const RGBColor *labelColor, PlotIconRefFlags flags, IconRef icon);
CF_EXTERN_C_END
