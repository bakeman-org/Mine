/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreFoundation/CFRunLoop.h>
#include <mach/mach_types.h>
#ifdef __cplusplus
extern "C" {
#endif
typedef struct __CFMachPort *CFMachPortRef;
typedef void (*CFMachPortCallBack)(CFMachPortRef, void *, CFIndex, void *);
typedef void (*CFMachPortInvalidationCallBack)(CFMachPortRef, void *);
typedef struct {
    CFIndex version;
    void *info;
    const void *(*retain)(const void *);
    void (*release)(const void *);
    CFStringRef (*copyDescription)(const void *);
} CFMachPortContext;

CFTypeID CFMachPortGetTypeID(void);
CFMachPortRef CFMachPortCreate(CFAllocatorRef, CFMachPortCallBack, CFMachPortContext *, Boolean *);
CFMachPortRef CFMachPortCreateWithPort(CFAllocatorRef, mach_port_t, CFMachPortCallBack,
                                      CFMachPortContext *, Boolean *);
mach_port_t CFMachPortGetPort(CFMachPortRef);
void CFMachPortGetContext(CFMachPortRef, CFMachPortContext *);
Boolean CFMachPortIsValid(CFMachPortRef);
void CFMachPortInvalidate(CFMachPortRef);
CFMachPortInvalidationCallBack CFMachPortGetInvalidationCallBack(CFMachPortRef);
void CFMachPortSetInvalidationCallBack(CFMachPortRef, CFMachPortInvalidationCallBack);
CFIndex CFMachPortGetQueuedMessageCount(CFMachPortRef);
CFRunLoopSourceRef CFMachPortCreateRunLoopSource(CFAllocatorRef, CFMachPortRef, CFIndex);
#ifdef __cplusplus
}
#endif
