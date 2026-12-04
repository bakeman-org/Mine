/* SPDX-License-Identifier: MIT -- LP64 CoreGraphics geometry uses the same layout as NSGeometry. */
#pragma once
#include <Foundation/NSGeometry.h>
#include <stdbool.h>
#include <stdint.h>
#include <math.h>
#include <CoreFoundation/CFString.h>
#include <CoreFoundation/CFData.h>
#include <CoreGraphics/CGDataProvider.h>
typedef uint32_t CGDirectDisplayID;
typedef int32_t CGError;
typedef uint32_t CGDisplayFadeReservationToken;
typedef float CGDisplayReservationInterval,CGDisplayFadeInterval,CGDisplayBlendFraction;
typedef void (*CGScreenRefreshCallback)(uint32_t count,const CGRect *rectangles,void *userInfo);
typedef uint32_t CGDisplayChangeSummaryFlags;
typedef void (*CGDisplayReconfigurationCallBack)(CGDirectDisplayID,CGDisplayChangeSummaryFlags,void *);
enum { kCGDisplayBeginConfigurationFlag=1<<0,kCGDisplayMovedFlag=1<<1,kCGDisplaySetMainFlag=1<<2,
       kCGDisplaySetModeFlag=1<<3,kCGDisplayAddFlag=1<<4,kCGDisplayRemoveFlag=1<<5,
       kCGDisplayEnabledFlag=1<<8,kCGDisplayDisabledFlag=1<<9,kCGDisplayMirrorFlag=1<<10,
       kCGDisplayUnMirrorFlag=1<<11,kCGDisplayDesktopShapeChangedFlag=1<<12 };
enum { kCGErrorSuccess=0,kCGErrorFailure=1000,kCGErrorIllegalArgument=1001,
       kCGErrorCannotComplete=1004,kCGErrorNotImplemented=1006 };
typedef struct CGEvent *CGEventRef;
typedef struct CGEventSource *CGEventSourceRef;
typedef struct CGRegion *CGRegionRef;
typedef uint32_t CGEventField;
enum { kCGMouseEventClickState = 1, kCGMouseEventDeltaX = 6, kCGMouseEventDeltaY = 7,
       kCGKeyboardEventKeycode = 9 };
typedef uint32_t CGEventType;
typedef uint32_t CGMouseButton;
enum { kCGMouseButtonLeft = 0, kCGMouseButtonRight = 1, kCGMouseButtonCenter = 2 };
typedef uint16_t CGKeyCode;
typedef uint64_t CGEventFlags, CGEventTimestamp;
typedef int32_t CGEventSourceStateID;
enum { kCGEventSourceStatePrivate = -1, kCGEventSourceStateCombinedSessionState = 0,
       kCGEventSourceStateHIDSystemState = 1 };
enum { kCGEventKeyDown = 10, kCGEventKeyUp = 11 };
typedef struct CGImage *CGImageRef;
typedef struct CGColor *CGColorRef;
typedef struct CGColorSpace *CGColorSpaceRef;
typedef struct CGPattern *CGPatternRef;
typedef int32_t CGColorSpaceModel;
enum { kCGColorSpaceModelUnknown=-1,kCGColorSpaceModelMonochrome=0,kCGColorSpaceModelRGB=1,
 kCGColorSpaceModelCMYK=2,kCGColorSpaceModelLab=3,kCGColorSpaceModelDeviceN=4,
 kCGColorSpaceModelIndexed=5,kCGColorSpaceModelPattern=6,kCGColorSpaceModelXYZ=7 };
#ifdef __cplusplus
extern "C" {
#endif
extern const CFStringRef kCGDisplayStreamSourceRect;
extern const CFStringRef kCGDisplayStreamDestinationRect;
extern const CFStringRef kCGDisplayStreamColorSpace;
extern const CFStringRef kCGDisplayStreamMinimumFrameTime;
extern const CFStringRef kCGDisplayStreamPreserveAspectRatio;
extern const CFStringRef kCGDisplayStreamShowCursor;
extern const CFStringRef kCGDisplayStreamQueueDepth;
extern const CFStringRef kCGDisplayStreamYCbCrMatrix;
extern const CGRect CGRectZero, CGRectNull, CGRectInfinite;
extern const CGSize CGSizeZero;
extern const CGPoint CGPointZero;
static inline CGPoint CGPointMake(CGFloat x,CGFloat y){return (CGPoint){x,y};}
static inline CGSize CGSizeMake(CGFloat width,CGFloat height){return (CGSize){width,height};}
static inline CGRect CGRectMake(CGFloat x,CGFloat y,CGFloat width,CGFloat height){return (CGRect){{x,y},{width,height}};}
static inline bool CGPointEqualToPoint(CGPoint a,CGPoint b){return a.x==b.x&&a.y==b.y;}
static inline bool CGSizeEqualToSize(CGSize a,CGSize b){return a.width==b.width&&a.height==b.height;}
static inline bool CGRectIsNull(CGRect r) { return r.origin.x==INFINITY && r.origin.y==INFINITY; }
static inline CGFloat CGRectGetMinX(CGRect r) { return fmin(r.origin.x,r.origin.x+r.size.width); }
static inline CGFloat CGRectGetMinY(CGRect r) { return fmin(r.origin.y,r.origin.y+r.size.height); }
static inline CGFloat CGRectGetMaxX(CGRect r) { return fmax(r.origin.x,r.origin.x+r.size.width); }
static inline CGFloat CGRectGetMaxY(CGRect r) { return fmax(r.origin.y,r.origin.y+r.size.height); }
static inline CGFloat CGRectGetMidX(CGRect r) { return r.origin.x+r.size.width/2; }
static inline CGFloat CGRectGetMidY(CGRect r) { return r.origin.y+r.size.height/2; }
static inline CGFloat CGRectGetWidth(CGRect r) { return fabs(r.size.width); }
static inline CGFloat CGRectGetHeight(CGRect r) { return fabs(r.size.height); }
bool CGPointMakeWithDictionaryRepresentation(CFDictionaryRef,CGPoint *);
bool CGSizeMakeWithDictionaryRepresentation(CFDictionaryRef,CGSize *);
bool CGRectMakeWithDictionaryRepresentation(CFDictionaryRef,CGRect *);
CFDictionaryRef CGPointCreateDictionaryRepresentation(CGPoint);
CFDictionaryRef CGSizeCreateDictionaryRepresentation(CGSize);
CFDictionaryRef CGRectCreateDictionaryRepresentation(CGRect);
typedef uint32_t CGRectEdge;
enum { CGRectMinXEdge=0,CGRectMinYEdge=1,CGRectMaxXEdge=2,CGRectMaxYEdge=3 };
void CGRectDivide(CGRect,CGRect *,CGRect *,CGFloat,CGRectEdge);
bool CGRectEqualToRect(CGRect, CGRect);
bool CGRectIsInfinite(CGRect);
bool CGRectContainsPoint(CGRect, CGPoint);
bool CGRectContainsRect(CGRect, CGRect);
bool CGRectIntersectsRect(CGRect, CGRect);
CGRect CGRectIntersection(CGRect, CGRect);
CGRect CGRectInset(CGRect, CGFloat dx, CGFloat dy);
CGRect CGRectOffset(CGRect, CGFloat dx, CGFloat dy);
CGRect CGRectUnion(CGRect, CGRect);
CGRect CGRectStandardize(CGRect);
CGRect CGRectIntegral(CGRect);
bool CGRectIsEmpty(CGRect);
CGError CGGetOnlineDisplayList(uint32_t, CGDirectDisplayID *, uint32_t *);
CGError CGGetActiveDisplayList(uint32_t, CGDirectDisplayID *, uint32_t *);
#ifdef __OBJC__
id CGDirectDisplayCopyCurrentMetalDevice(CGDirectDisplayID display);
#else
void *CGDirectDisplayCopyCurrentMetalDevice(CGDirectDisplayID display);
#endif
CGDirectDisplayID CGMainDisplayID(void);
uint32_t CGDisplayIOServicePort(CGDirectDisplayID display);
#define kCGDirectMainDisplay CGMainDisplayID()
CGRect CGDisplayBounds(CGDirectDisplayID);
double CGDisplayRotation(CGDirectDisplayID);
bool CGDisplayUsesOpenGLAcceleration(CGDirectDisplayID);
size_t CGDisplayPixelsWide(CGDirectDisplayID);
size_t CGDisplayPixelsHigh(CGDirectDisplayID);
uint32_t CGDisplayIsBuiltin(CGDirectDisplayID);
uint32_t CGDisplayIsMain(CGDirectDisplayID);
CGColorSpaceRef CGDisplayCopyColorSpace(CGDirectDisplayID display);
CGImageRef CGDisplayCreateImage(CGDirectDisplayID);
CGImageRef CGDisplayCreateImageForRect(CGDirectDisplayID,CGRect);
CGError CGDisplayRegisterReconfigurationCallback(CGDisplayReconfigurationCallBack,void *);
CGError CGDisplayRemoveReconfigurationCallback(CGDisplayReconfigurationCallBack,void *);
CGError CGDisplayCapture(CGDirectDisplayID);
CGError CGDisplayRelease(CGDirectDisplayID);
void CGRestorePermanentDisplayConfiguration(void);
CGError CGSSetWindowBackgroundBlurRadius(void *,uint64_t,uint64_t);
CGEventRef CGEventCreate(CGEventSourceRef);
CGPoint CGEventGetLocation(CGEventRef);
CGEventRef CGEventCreateKeyboardEvent(CGEventSourceRef, CGKeyCode, bool keyDown);
bool CGEventSourceKeyState(CGEventSourceStateID, CGKeyCode);
bool CGEventSourceButtonState(CGEventSourceStateID, CGMouseButton);
void CGEventSetFlags(CGEventRef, CGEventFlags);
CGEventFlags CGEventGetFlags(CGEventRef);
void CGEventSetTimestamp(CGEventRef, CGEventTimestamp);
CGEventTimestamp CGEventGetTimestamp(CGEventRef);
CGEventType CGEventGetType(CGEventRef);
int64_t CGEventGetIntegerValueField(CGEventRef,CGEventField);
CGEventRef CGEventCreateFromData(CGEventSourceRef,CFDataRef);
CFDataRef CGEventCreateData(CFAllocatorRef,CGEventRef);
CGEventSourceRef CGEventSourceCreate(CGEventSourceStateID);
CGEventFlags CGEventSourceFlagsState(CGEventSourceStateID);
void CGEventKeyboardSetUnicodeString(CGEventRef,unsigned long,const unsigned short *);
void CGEventSourceSetLocalEventsSuppressionInterval(CGEventSourceRef,CFTimeInterval);
CGEventRef CGEventCreateMouseEvent(CGEventSourceRef,CGEventType,CGPoint,CGMouseButton);
void CGEventPost(uint32_t tap,CGEventRef);
typedef uint64_t CGEventMask;
void *CGEventTapCreateForPid(int pid,uint32_t tap,uint32_t placement,uint32_t options,
    CGEventMask mask,void *callback,void *userInfo);
void CGEventTapEnable(void *tap,bool enable);
CFTimeInterval CGEventSourceSecondsSinceLastEventType(CGEventSourceRef,CGEventType);
void CGGetLastMouseDelta(int32_t *deltaX,int32_t *deltaY);
#include <CoreGraphics/CGAffineTransform.h>
void *_CGSDefaultConnection(void);
CGError CGSSetDenyWindowServerConnections(void *,Boolean);
CGError CGSSetWindowCaptureExcludeShape(void *,uint64_t,void *);
CGError CGSSetWindowTransform(void *,uint64_t,CGAffineTransform);
CGError CGAssociateMouseAndMouseCursorPosition(uint32_t connected);
CGError CGWarpMouseCursorPosition(CGPoint point);
CGError CGDisplayMoveCursorToPoint(CGDirectDisplayID display,CGPoint point);
CGError CGAcquireDisplayFadeReservation(CGDisplayReservationInterval,CGDisplayFadeReservationToken *);
CGError CGReleaseDisplayFadeReservation(CGDisplayFadeReservationToken);
CGError CGDisplayFade(CGDisplayFadeReservationToken,CGDisplayFadeInterval,CGDisplayBlendFraction,
    CGDisplayBlendFraction,float,float,float,int32_t synchronous);
CGError CGRegisterScreenRefreshCallback(CGScreenRefreshCallback,void *);
void CGUnregisterScreenRefreshCallback(CGScreenRefreshCallback,void *);
CGColorRef CGColorCreateGenericGray(CGFloat white, CGFloat alpha);
extern CFStringRef const kCGColorSpaceGenericGray,kCGColorSpaceGenericRGB,kCGColorSpaceGenericCMYK;
extern CFStringRef const kCGColorSpaceExtendedGray,kCGColorSpaceGenericGrayGamma2_2,kCGColorSpaceGenericRGBLinear,kCGColorSpaceROMMRGB;
extern CFStringRef const kCGColorSpaceSRGB,kCGColorSpaceLinearSRGB,kCGColorSpaceExtendedSRGB,kCGColorSpaceExtendedLinearSRGB;
extern CFStringRef const kCGColorSpaceDisplayP3,kCGColorSpaceITUR_2020,kCGColorSpaceITUR_709;
extern CFStringRef const kCGColorBlack,kCGColorWhite,kCGColorClear;
typedef const struct __ColorSyncProfile *ColorSyncProfileRef;
extern CFStringRef const kCGColorSpaceACESCGLinear, kCGColorSpaceAdobeRGB1998, kCGColorSpaceDCIP3;
extern CFStringRef const kCGColorSpaceExtendedDisplayP3, kCGColorSpaceLinearDisplayP3, kCGColorSpaceExtendedLinearDisplayP3;
extern CFStringRef const kCGColorSpaceExtendedITUR_2020, kCGColorSpaceLinearITUR_2020, kCGColorSpaceExtendedLinearITUR_2020;
extern CFStringRef const kCGColorSpaceDisplayP3_PQ, kCGColorSpaceDisplayP3_HLG;
extern CFStringRef const kCGColorSpaceITUR_709_PQ, kCGColorSpaceITUR_709_HLG;
extern CFStringRef const kCGColorSpaceITUR_2100_PQ, kCGColorSpaceITUR_2100_HLG;
CGColorSpaceRef CGColorSpaceCreateIndexed(CGColorSpaceRef, size_t lastIndex, const unsigned char *colorTable);
CGColorSpaceRef CGColorSpaceCreatePattern(CGColorSpaceRef baseSpace);
CGColorSpaceRef CGColorSpaceGetBaseColorSpace(CGColorSpaceRef);
size_t CGColorSpaceGetColorTableCount(CGColorSpaceRef);
void CGColorSpaceGetColorTable(CGColorSpaceRef, unsigned char *table);
CGColorSpaceRef CGColorSpaceCreateExtended(CGColorSpaceRef);
CGColorSpaceRef CGColorSpaceCreateWithICCProfile(CFDataRef);
CFDataRef CGColorSpaceCopyICCProfile(CGColorSpaceRef);
CGColorSpaceRef CGColorSpaceCreateICCBased(size_t,const CGFloat *,CGDataProviderRef,CGColorSpaceRef);
CFStringRef CGColorSpaceCopyICCProfileDescription(CGColorSpaceRef);
CGColorSpaceRef CGColorSpaceCreateWithColorSyncProfile(ColorSyncProfileRef, CFDictionaryRef options);
bool CGColorSpaceIsHLGBased(CGColorSpaceRef);
bool CGColorSpaceIsPQBased(CGColorSpaceRef);
bool CGColorSpaceUsesITUR_2100TF(CGColorSpaceRef);
bool CGColorSpaceUsesExtendedRange(CGColorSpaceRef);
CGColorSpaceRef CGColorSpaceCreateWithName(CFStringRef);
CGColorSpaceRef CGColorSpaceCreateDeviceRGB(void);
CGColorSpaceRef CGColorSpaceCreateDeviceGray(void);
CGColorSpaceRef CGColorSpaceCreateDeviceCMYK(void);
CGColorSpaceRef CGColorSpaceRetain(CGColorSpaceRef);
void CGColorSpaceRelease(CGColorSpaceRef);
CGColorSpaceModel CGColorSpaceGetModel(CGColorSpaceRef);
size_t CGColorSpaceGetNumberOfComponents(CGColorSpaceRef);
CFStringRef CGColorSpaceCopyName(CGColorSpaceRef);
CFStringRef CGColorSpaceGetName(CGColorSpaceRef);
CFDataRef CGColorSpaceCopyICCData(CGColorSpaceRef);
CGColorSpaceRef CGColorSpaceCreateWithICCData(CFDataRef);
bool CGColorSpaceIsWideGamutRGB(CGColorSpaceRef);
CFTypeID CGColorSpaceGetTypeID(void);
typedef const struct CGColorConversionInfo *CGColorConversionInfoRef;
CGColorConversionInfoRef CGColorConversionInfoCreate(CGColorSpaceRef,CGColorSpaceRef);
CFTypeID CGColorConversionInfoGetTypeID(void);
CGColorRef CGColorCreate(CGColorSpaceRef,const CGFloat *);
CGColorRef CGColorCreateWithPattern(CGColorSpaceRef space, CGPatternRef pattern, const CGFloat *components);
CGPatternRef CGColorGetPattern(CGColorRef color);
bool CGColorEqualToColor(CGColorRef first, CGColorRef second);
CGColorRef CGColorCreateGenericRGB(CGFloat,CGFloat,CGFloat,CGFloat);
CGColorRef CGColorRetain(CGColorRef);
CFTypeID CGColorGetTypeID(void);
CGColorRef CGColorCreateCopy(CGColorRef);
CGColorRef CGColorCreateCopyWithAlpha(CGColorRef,CGFloat);
CGColorRef CGColorGetConstantColor(CFStringRef);
CGColorSpaceRef CGColorGetColorSpace(CGColorRef);
CGFloat CGColorGetAlpha(CGColorRef);
void CGColorRelease(CGColorRef);
size_t CGColorGetNumberOfComponents(CGColorRef);
const CGFloat *CGColorGetComponents(CGColorRef);
#ifdef __cplusplus
}
#endif

#include <CoreGraphics/CGAffineTransform.h>
#include <CoreGraphics/CGDataProvider.h>
#include <CoreGraphics/CGFont.h>
#include <CoreGraphics/CGPath.h>
#include <CoreGraphics/CGImage.h>

#include <CoreGraphics/CGContext.h>
#include <CoreGraphics/CGBitmapContext.h>
#include <CoreFoundation/CFDictionary.h>
#ifdef __cplusplus
extern "C" {
#endif
CGColorRef CGColorCreateCopyByMatchingToColorSpace(CGColorSpaceRef,CGColorRenderingIntent,CGColorRef,CFDictionaryRef);
#ifdef __cplusplus
}
#endif

#include <CoreGraphics/CGResources.h>

#include <CoreGraphics/CGWindow.h>
#include <CoreGraphics/CGCompat.h>

