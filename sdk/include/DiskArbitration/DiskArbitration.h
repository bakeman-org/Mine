/* SPDX-License-Identifier: MIT -- independently authored readonly Disk Arbitration ABI. */
#pragma once
#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOKitLib.h>
#ifdef __cplusplus
extern "C" {
#endif
typedef struct __DASession *DASessionRef;
typedef struct __DADisk *DADiskRef;
typedef struct __DADissenter *DADissenterRef;
typedef uint32_t DADiskUnmountOptions, DADiskEjectOptions;
enum { kDADiskUnmountOptionDefault = 0, kDADiskUnmountOptionForce = 0x00080000,
       kDADiskUnmountOptionWhole = 0x00000001 };
enum { kDADiskEjectOptionDefault = 0, kDADiskEjectOptionForce = 0x00080000 };
typedef void (*DADiskUnmountCallback)(DADiskRef, DADissenterRef, void *);
typedef void (*DADiskEjectCallback)(DADiskRef, DADissenterRef, void *);
typedef void (*DADiskAppearedCallback)(DADiskRef,void *);
typedef void (*DADiskDisappearedCallback)(DADiskRef,void *);
typedef void (*DADiskDescriptionChangedCallback)(DADiskRef,CFArrayRef,void *);
extern const CFStringRef kDADiskDescriptionDeviceInternalKey;
extern const CFStringRef kDADiskDescriptionDeviceRevisionKey;
extern const CFStringRef kDADiskDescriptionDeviceVendorKey;
extern const CFStringRef kDADiskDescriptionMediaBSDNameKey;
extern const CFStringRef kDADiskDescriptionDeviceModelKey;
extern const CFStringRef kDADiskDescriptionMediaNameKey;
extern const CFStringRef kDADiskDescriptionMediaRemovableKey;
extern const CFStringRef kDADiskDescriptionMediaSizeKey;
extern const CFStringRef kDADiskDescriptionVolumeKindKey;
extern const CFStringRef kDADiskDescriptionVolumeMountableKey;
extern const CFStringRef kDADiskDescriptionVolumeNameKey;
extern const CFStringRef kDADiskDescriptionVolumePathKey;
extern const CFStringRef kDADiskDescriptionVolumeUUIDKey; /* CFUUIDRef description value */
extern CFDictionaryRef kDADiskDescriptionMatchVolumeMountable;
extern CFArrayRef kDADiskDescriptionWatchVolumePath;
DASessionRef DASessionCreate(CFAllocatorRef);
void DASessionScheduleWithRunLoop(DASessionRef,CFRunLoopRef,CFStringRef);
void DASessionUnscheduleFromRunLoop(DASessionRef,CFRunLoopRef,CFStringRef);
DADiskRef DADiskCreateFromVolumePath(CFAllocatorRef,DASessionRef,CFURLRef);
DADiskRef DADiskCreateFromBSDName(CFAllocatorRef,DASessionRef,const char *);
CFDictionaryRef DADiskCopyDescription(DADiskRef);
const char *DADiskGetBSDName(DADiskRef);
DADiskRef DADiskCopyWholeDisk(DADiskRef);
io_object_t DADiskCopyIOMedia(DADiskRef);
void DADiskUnmount(DADiskRef, DADiskUnmountOptions, DADiskUnmountCallback, void *);
void DADiskEject(DADiskRef, DADiskEjectOptions, DADiskEjectCallback, void *);
void DARegisterDiskAppearedCallback(DASessionRef,CFDictionaryRef,DADiskAppearedCallback,void *);
void DARegisterDiskDisappearedCallback(DASessionRef,CFDictionaryRef,DADiskDisappearedCallback,void *);
void DARegisterDiskDescriptionChangedCallback(DASessionRef,CFDictionaryRef,CFArrayRef,DADiskDescriptionChangedCallback,void *);
#ifdef __cplusplus
}
#endif
