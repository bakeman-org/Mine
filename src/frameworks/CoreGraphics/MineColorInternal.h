/* SPDX-License-Identifier: MIT -- shared calibrated RGB conversion. */
#pragma once
#include <CoreGraphics/CoreGraphics.h>
#ifdef __cplusplus
extern "C" {
#endif
CGColorSpaceRef mine_cgcolor_create_video_space(unsigned primaries, unsigned transfer, double gamma);
CGColorConversionInfoRef mine_cgcolor_create_conversion(CGColorSpaceRef, CGColorSpaceRef, CGColorRenderingIntent);
bool mine_cgcolor_transform_components(CGColorConversionInfoRef, unsigned inputChannels, const double *,
                                       unsigned outputChannels, double *, size_t pixels);
bool mine_cgcolor_convert_rgb(CGColorSpaceRef,CGColorSpaceRef,CGColorRenderingIntent,const double[3],double[3]);
bool mine_cgcolor_convert_rgba8(CGColorSpaceRef,CGColorSpaceRef,unsigned char *,size_t);
bool mine_cgcolor_space_equal(CGColorSpaceRef, CGColorSpaceRef);
CGColorSpaceRef mine_cgcolor_pattern_base(CGColorSpaceRef);
#ifdef __cplusplus
}
#endif
