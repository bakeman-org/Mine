/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreFoundation/CFArray.h>
#include <CoreFoundation/CFString.h>
#include <CoreGraphics/CGImage.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
typedef uint32_t CGWindowID,CGWindowListOption,CGWindowSharingType,CGWindowBackingType,CGWindowImageOption;
typedef int32_t CGWindowLevel;
enum { kCGNullWindowID=0, kCGWindowListOptionAll=0, kCGWindowListOptionOnScreenOnly=1,
       kCGWindowListOptionOnScreenAboveWindow=2, kCGWindowListOptionOnScreenBelowWindow=4,
       kCGWindowListOptionIncludingWindow=8, kCGWindowListExcludeDesktopElements=16 };
enum { kCGWindowSharingNone=0, kCGWindowSharingReadOnly=1, kCGWindowSharingReadWrite=2 };
enum { kCGBackingStoreRetained=0, kCGBackingStoreNonretained=1, kCGBackingStoreBuffered=2 };
enum { kCGWindowImageDefault=0, kCGWindowImageBoundsIgnoreFraming=1<<0,
       kCGWindowImageShouldBeOpaque=1<<1, kCGWindowImageOnlyShadows=1<<2,
       kCGWindowImageBestResolution=1<<3, kCGWindowImageNominalResolution=1<<4 };
extern CFStringRef const kCGWindowNumber,kCGWindowLayer,kCGWindowBounds,kCGWindowSharingState;
extern CFStringRef const kCGWindowAlpha,kCGWindowOwnerPID,kCGWindowMemoryUsage,kCGWindowStoreType;
extern CFStringRef const kCGWindowName,kCGWindowOwnerName,kCGWindowIsOnscreen;
CGWindowLevel CGShieldingWindowLevel(void);
typedef enum CGWindowLevelKey {
    kCGBaseWindowLevelKey=0, kCGMinimumWindowLevelKey, kCGMaximumWindowLevelKey,
    kCGDesktopWindowLevelKey, kCGDesktopIconWindowLevelKey, kCGNormalWindowLevelKey,
    kCGFloatingWindowLevelKey, kCGTornOffMenuWindowLevelKey, kCGDockWindowLevelKey,
    kCGMainMenuWindowLevelKey, kCGStatusWindowLevelKey, kCGModalPanelWindowLevelKey,
    kCGPopUpMenuWindowLevelKey, kCGDraggingWindowLevelKey, kCGScreenSaverWindowLevelKey,
    kCGAssistiveTechHighWindowLevelKey, kCGNumberOfWindowLevelKeys
} CGWindowLevelKey;
CGWindowLevel CGWindowLevelForKey(CGWindowLevelKey key);
int32_t CGSSetWindowAlpha(uint32_t connection,CGWindowID window,float alpha);
int32_t CGSDisableUpdate(uint32_t connection);
int32_t CGSReenableUpdate(uint32_t connection);
typedef struct { float x,y; } CGSWarpCoordinate;
typedef struct { CGSWarpCoordinate localPoint,globalPoint; } CGSWarpPoint;
int32_t CGSSetWindowWarp(uint32_t connection,CGWindowID window,int32_t columns,int32_t rows,
                         const CGSWarpPoint *points);
enum { kCGSEventNotificationSymbolicHotKeyChanged=760,
       kCGSEventNotificationSymbolicHotKeyDisabled=761,
       kCGSEventNotificationSymbolicHotKeyEnabled=762 };
typedef void (*CGSNotifyProcPtr)(uint32_t type,void *data,unsigned int length,void *context);
int32_t CGSRegisterNotifyProc(CGSNotifyProcPtr callback,uint32_t type,void *context);
int32_t CGSRemoveNotifyProc(CGSNotifyProcPtr callback,uint32_t type,void *context);
CFArrayRef CGWindowListCopyWindowInfo(CGWindowListOption,CGWindowID);
CFArrayRef CGWindowListCreate(CGWindowListOption,CGWindowID);
CFArrayRef CGWindowListCreateDescriptionFromArray(CFArrayRef);
CGImageRef CGWindowListCreateImage(CGRect,CGWindowListOption,CGWindowID,CGWindowImageOption);
CGImageRef CGWindowListCreateImageFromArray(CGRect,CFArrayRef,CGWindowImageOption);
#ifdef __cplusplus
}
#endif
