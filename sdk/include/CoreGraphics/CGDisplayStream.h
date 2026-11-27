/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreGraphics/CoreGraphics.h>
#include <CoreFoundation/CFRunLoop.h>
#include <IOSurface/IOSurfaceRef.h>
#if __has_include(<dispatch/dispatch.h>)
#include <dispatch/dispatch.h>
#else
typedef struct dispatch_queue_s *dispatch_queue_t;
#endif
#ifdef __cplusplus
extern "C" {
#endif
typedef struct __CGDisplayStream *CGDisplayStreamRef;
typedef struct __CGDisplayStreamUpdate *CGDisplayStreamUpdateRef;
typedef int32_t CGDisplayStreamFrameStatus,CGDisplayStreamUpdateRectType;
enum { kCGDisplayStreamFrameStatusFrameComplete=0,kCGDisplayStreamFrameStatusFrameIdle,
       kCGDisplayStreamFrameStatusFrameBlank,kCGDisplayStreamFrameStatusStopped };
enum { kCGDisplayStreamUpdateRefreshedRects=0,kCGDisplayStreamUpdateMovedRects,
       kCGDisplayStreamUpdateDirtyRects,kCGDisplayStreamUpdateReducedDirtyRects };
typedef void (^CGDisplayStreamFrameAvailableHandler)(CGDisplayStreamFrameStatus,uint64_t,IOSurfaceRef,CGDisplayStreamUpdateRef);
CFTypeID CGDisplayStreamGetTypeID(void);
CFTypeID CGDisplayStreamUpdateGetTypeID(void);
CGDisplayStreamRef CGDisplayStreamCreate(CGDirectDisplayID,size_t,size_t,int32_t,CFDictionaryRef,CGDisplayStreamFrameAvailableHandler);
CGDisplayStreamRef CGDisplayStreamCreateWithDispatchQueue(CGDirectDisplayID,size_t,size_t,int32_t,CFDictionaryRef,dispatch_queue_t,CGDisplayStreamFrameAvailableHandler);
CFRunLoopSourceRef CGDisplayStreamGetRunLoopSource(CGDisplayStreamRef);
CGError CGDisplayStreamStart(CGDisplayStreamRef);
CGError CGDisplayStreamStop(CGDisplayStreamRef);
const CGRect *CGDisplayStreamUpdateGetRects(CGDisplayStreamUpdateRef,CGDisplayStreamUpdateRectType,size_t *);
size_t CGDisplayStreamUpdateGetDropCount(CGDisplayStreamUpdateRef);
void CGDisplayStreamUpdateGetMovedRectsDelta(CGDisplayStreamUpdateRef,CGFloat *,CGFloat *);
#ifdef __cplusplus
}
#endif
