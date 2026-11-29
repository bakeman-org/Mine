/* SPDX-License-Identifier: MIT */
#include <CoreGraphics/CoreGraphics.h>

void CGContextClipToMask(CGContextRef context, CGRect rect, CGImageRef mask)
{
    (void)context;
    (void)rect;
    (void)mask;
}

int CGContextGetFontSmoothingStyle(CGContextRef context)
{
    (void)context;
    return 0;
}

void CGContextSetFontSmoothingStyle(CGContextRef context, int style)
{
    (void)context;
    (void)style;
}

CGEventRef CGEventCreateCopy(CGEventRef event)
{
    return event;
}

void CGEventSetIntegerValueField(CGEventRef event, int field, int64_t value)
{
    (void)event;
    (void)field;
    (void)value;
}

CGEventTapRef CGEventTapCreate(CGEventTapLocation location, CGEventTapPlacement placement,
    CGEventTapOptions options, uint64_t events, CGEventTapCallBack callback, void *userInfo)
{
    (void)location;
    (void)placement;
    (void)options;
    (void)events;
    (void)callback;
    (void)userInfo;
    return NULL;
}

bool CGFontGetGlyphAdvances(CGFontRef font, const CGGlyph *glyphs, size_t count, int *advances)
{
    (void)font;
    (void)glyphs;
    if (!advances) return false;
    for (size_t i = 0; i < count; ++i) advances[i] = 0;
    return false;
}

int CGFontGetUnitsPerEm(CGFontRef font)
{
    (void)font;
    return 1000;
}

CGImageRef CGImageCreateWithPNGDataProvider(CGDataProviderRef provider,
    const CFDictionaryRef *options, bool shouldInterpolate, CGColorRenderingIntent intent)
{
    (void)provider;
    (void)options;
    (void)shouldInterpolate;
    (void)intent;
    return NULL;
}

int CGSRemoveWindowFilter(int connection, int window, int filter)
{
    (void)connection;
    (void)window;
    (void)filter;
    return 0;
}

int CGSReleaseCIFilter(int connection, int filter)
{
    (void)connection;
    (void)filter;
    return 0;
}

CFDictionaryRef CGSessionCopyCurrentDictionary(void)
{
    return NULL;
}
