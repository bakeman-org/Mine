/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreGraphics/CGContext.h>
typedef void (*CGBitmapContextReleaseDataCallback)(void *releaseInfo,void *data);
#ifdef __cplusplus
extern "C" {
#endif
CGContextRef CGBitmapContextCreate(void *,size_t,size_t,size_t,size_t,CGColorSpaceRef,CGBitmapInfo);
CGContextRef CGBitmapContextCreateWithData(void *,size_t,size_t,size_t,size_t,CGColorSpaceRef,CGBitmapInfo,CGBitmapContextReleaseDataCallback,void *);
void *CGBitmapContextGetData(CGContextRef);
size_t CGBitmapContextGetWidth(CGContextRef);
size_t CGBitmapContextGetHeight(CGContextRef);
size_t CGBitmapContextGetBitsPerComponent(CGContextRef);
size_t CGBitmapContextGetBitsPerPixel(CGContextRef);
size_t CGBitmapContextGetBytesPerRow(CGContextRef);
CGColorSpaceRef CGBitmapContextGetColorSpace(CGContextRef);
CGImageAlphaInfo CGBitmapContextGetAlphaInfo(CGContextRef);
CGBitmapInfo CGBitmapContextGetBitmapInfo(CGContextRef);
CGImageRef CGBitmapContextCreateImage(CGContextRef);
#ifdef __cplusplus
}
#endif
