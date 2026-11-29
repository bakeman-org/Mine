/* SPDX-License-Identifier: MIT -- additional public CoreGraphics ABI used by guests. */
#pragma once
#include <CoreGraphics/CoreGraphics.h>
#include <CoreGraphics/CGContext.h>
#include <CoreGraphics/CGFont.h>
#include <CoreGraphics/CGImage.h>
#include <stdint.h>
#include <stddef.h>
#ifdef __cplusplus
extern "C" {
#endif

void CGContextClipToMask(CGContextRef context, CGRect rect, CGImageRef mask);
int CGContextGetFontSmoothingStyle(CGContextRef context);
void CGContextSetFontSmoothingStyle(CGContextRef context, int style);
CGEventRef CGEventCreateCopy(CGEventRef event);
void CGEventSetIntegerValueField(CGEventRef event, int field, int64_t value);
typedef struct CGEventTap *CGEventTapRef;
typedef uint32_t CGEventTapLocation, CGEventTapPlacement, CGEventTapOptions;
typedef void *(*CGEventTapCallBack)(void *proxy, CGEventRef event, void *userInfo);
CGEventTapRef CGEventTapCreate(CGEventTapLocation location, CGEventTapPlacement placement,
    CGEventTapOptions options, uint64_t events, CGEventTapCallBack callback, void *userInfo);
bool CGFontGetGlyphAdvances(CGFontRef font, const CGGlyph *glyphs, size_t count, int *advances);
int CGFontGetUnitsPerEm(CGFontRef font);
CGImageRef CGImageCreateWithPNGDataProvider(CGDataProviderRef provider,
    const CFDictionaryRef *options, bool shouldInterpolate, CGColorRenderingIntent intent);
int CGSRemoveWindowFilter(int connection, int window, int filter);
int CGSReleaseCIFilter(int connection, int filter);
CFDictionaryRef CGSessionCopyCurrentDictionary(void);

#ifdef __cplusplus
}
#endif
