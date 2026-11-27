/* SPDX-License-Identifier: MIT */
#import <ApplicationServices/Icons.h>
#import <ImageIO/ImageIO.h>
#import "../CoreServices/MineIconRefInternal.h"
#include <math.h>

OSStatus PlotIconRefInContext(CGContextRef context, const CGRect *rect, IconAlignmentType alignment,
    IconTransformType transform, const RGBColor *labelColor, PlotIconRefFlags flags, IconRef icon) {
    if (!context || !rect || !isfinite(rect->origin.x) || !isfinite(rect->origin.y) ||
        !isfinite(rect->size.width) || !isfinite(rect->size.height) ||
        rect->size.width <= 0 || rect->size.height <= 0)
        return -50;
    if (alignment != kAlignNone || transform != kTransformNone || flags != kPlotIconRefNormalFlags)
        return -58;
    (void)labelColor; // Untransformed artwork keeps its theme colors.

    CFDataRef pixels = MineIconRefPNGData(icon);
    if (!pixels) return -50;
    CGImageSourceRef source = CGImageSourceCreateWithData(pixels, NULL);
    CGImageRef image = source ? CGImageSourceCreateImageAtIndex(source, 0, NULL) : NULL;
    if (source) CFRelease(source);
    if (!image) return kIconServicesNoSuchIconErr;
    CGContextDrawImage(context, *rect, image);
    CGImageRelease(image);
    return 0;
}
