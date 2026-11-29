/* SPDX-License-Identifier: MIT -- CPU-accessible plane query subset. */
#pragma once
#include <IOSurface/IOSurfaceRef.h>
#include <CoreFoundation/CFBase.h>
#include <CoreFoundation/CFDictionary.h>
#include <CoreFoundation/CFString.h>
#include <mach/port.h>
#include <stddef.h>
#ifdef __cplusplus
extern "C" {
#endif
extern const CFStringRef kIOSurfaceBytesPerElement;
extern const CFStringRef kIOSurfacePixelFormat;
extern const CFStringRef kIOSurfaceHeight;
extern const CFStringRef kIOSurfaceWidth;
extern const CFStringRef kIOSurfaceAllocSize;
extern const CFStringRef kIOSurfaceBytesPerRow;
extern const CFStringRef kIOSurfaceCacheMode;
extern const CFStringRef kIOSurfaceIsGlobal;
extern const CFStringRef kIOSurfacePixelSizeCastingAllowed;
extern const CFStringRef kIOSurfaceName;
extern const CFStringRef kIOSurfaceColorSpace;
extern const CFStringRef kIOSurfaceICCProfile;
extern const CFStringRef kIOSurfaceElementWidth;
extern const CFStringRef kIOSurfaceElementHeight;
extern const CFStringRef kIOSurfaceOffset;
extern const CFStringRef kIOSurfacePlaneInfo, kIOSurfacePlaneWidth, kIOSurfacePlaneHeight;
extern const CFStringRef kIOSurfacePlaneBytesPerElement, kIOSurfacePlaneBytesPerRow;
extern const CFStringRef kIOSurfacePlaneOffset, kIOSurfacePlaneSize;
int IOSurfaceSetPurgeable(IOSurfaceRef, uint32_t, uint32_t *);
typedef uint32_t IOSurfaceID;
IOSurfaceRef IOSurfaceCreate(CFDictionaryRef);
CFTypeID IOSurfaceGetTypeID(void);
IOSurfaceID IOSurfaceGetID(IOSurfaceRef);
mach_port_t IOSurfaceCreateMachPort(IOSurfaceRef, CFDictionaryRef);
IOSurfaceRef IOSurfaceLookupFromMachPort(mach_port_t);
Boolean IOSurfaceAllowsPixelSizeCasting(IOSurfaceRef);
size_t IOSurfaceAlignProperty(CFStringRef,size_t);
void IOSurfaceSetValue(IOSurfaceRef,CFStringRef,CFTypeRef);
CFTypeRef IOSurfaceCopyValue(IOSurfaceRef,CFStringRef);
void IOSurfaceRemoveValue(IOSurfaceRef,CFStringRef);
void IOSurfaceIncrementUseCount(IOSurfaceRef);
void IOSurfaceDecrementUseCount(IOSurfaceRef);
int32_t IOSurfaceGetUseCount(IOSurfaceRef);
Boolean IOSurfaceIsInUse(IOSurfaceRef);
uint32_t IOSurfaceGetSeed(IOSurfaceRef);
int IOSurfaceLock(IOSurfaceRef,uint32_t,uint32_t *);
int IOSurfaceUnlock(IOSurfaceRef,uint32_t,uint32_t *);
size_t IOSurfaceGetWidth(IOSurfaceRef);
size_t IOSurfaceGetHeight(IOSurfaceRef);
size_t IOSurfaceGetBytesPerRow(IOSurfaceRef);
size_t IOSurfaceGetBytesPerElement(IOSurfaceRef);
size_t IOSurfaceGetAllocSize(IOSurfaceRef);
uint32_t IOSurfaceGetPixelFormat(IOSurfaceRef);
void *IOSurfaceGetBaseAddress(IOSurfaceRef);
size_t IOSurfaceGetPlaneCount(IOSurfaceRef);
size_t IOSurfaceGetWidthOfPlane(IOSurfaceRef,size_t);
size_t IOSurfaceGetHeightOfPlane(IOSurfaceRef,size_t);
size_t IOSurfaceGetBytesPerRowOfPlane(IOSurfaceRef,size_t);
size_t IOSurfaceGetBytesPerElementOfPlane(IOSurfaceRef,size_t);
void *IOSurfaceGetBaseAddressOfPlane(IOSurfaceRef,size_t);
#ifdef __cplusplus
}
#endif

#ifdef __OBJC__
#import <Foundation/NSCoder.h>
typedef NSString *IOSurfacePropertyKey __attribute__((swift_wrapper(struct)));
FOUNDATION_EXPORT IOSurfacePropertyKey const IOSurfacePropertyKeyWidth, IOSurfacePropertyKeyHeight;
FOUNDATION_EXPORT IOSurfacePropertyKey const IOSurfacePropertyKeyBytesPerElement, IOSurfacePropertyKeyBytesPerRow;
FOUNDATION_EXPORT IOSurfacePropertyKey const IOSurfacePropertyKeyPixelFormat, IOSurfacePropertyKeyPixelSizeCastingAllowed;

typedef enum __attribute__((flag_enum,enum_extensibility(open))) IOSurfaceLockOptions : uint32_t {
    IOSurfaceLockReadOnly = 1,
    IOSurfaceLockAvoidSync = 2,
} IOSurfaceLockOptions;
typedef enum __attribute__((enum_extensibility(open))) IOSurfacePurgeabilityState : uint32_t {
    IOSurfacePurgeabilityStateNonVolatile = 0,
    IOSurfacePurgeabilityStateVolatile = 1,
    IOSurfacePurgeabilityStateEmpty = 2,
    IOSurfacePurgeabilityStateKeepCurrent = 3,
} IOSurfacePurgeabilityState;

@interface IOSurface : NSObject <NSSecureCoding>
- (instancetype)initWithProperties:(NSDictionary<IOSurfacePropertyKey, id> *)properties;
@property(readonly) size_t allocationSize, width, height, bytesPerElement, bytesPerRow, planeCount;
@property(readonly) size_t elementWidth, elementHeight;
@property(readonly) uint32_t pixelFormat, seed;
@property(readonly) IOSurfaceID surfaceID;
@property(readonly) void *baseAddress;
@property(readonly) BOOL allowsPixelSizeCasting;
@property(readonly, getter=isInUse) BOOL inUse;
@property(readonly) int32_t localUseCount;
- (size_t)widthOfPlaneAtIndex:(size_t)plane;
- (size_t)heightOfPlaneAtIndex:(size_t)plane;
- (size_t)bytesPerRowOfPlaneAtIndex:(size_t)plane;
- (size_t)bytesPerElementOfPlaneAtIndex:(size_t)plane;
- (size_t)elementWidthOfPlaneAtIndex:(size_t)plane;
- (size_t)elementHeightOfPlaneAtIndex:(size_t)plane;
- (void *)baseAddressOfPlaneAtIndex:(size_t)plane;
- (int)lockWithOptions:(IOSurfaceLockOptions)options seed:(uint32_t *)seed;
- (int)unlockWithOptions:(IOSurfaceLockOptions)options seed:(uint32_t *)seed;
- (void)incrementUseCount;
- (void)decrementUseCount;
- (NSDictionary *)allAttachments;
- (id)attachmentForKey:(NSString *)key;
- (void)setAttachment:(id)value forKey:(NSString *)key;
- (void)setAllAttachments:(NSDictionary *)attachments;
- (void)removeAttachmentForKey:(NSString *)key;
- (void)removeAllAttachments;
- (int)setPurgeable:(IOSurfacePurgeabilityState)state oldState:(IOSurfacePurgeabilityState *)oldState;
@end
#endif
