/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreFoundation/CFBase.h>
#include <CoreFoundation/CFString.h>
#include <CoreFoundation/CFData.h>
#include <CoreFoundation/CFRunLoop.h>
#include <CoreFoundation/CFDate.h>
#ifdef __cplusplus
extern "C" {
#endif

typedef struct __CFMessagePort *CFMessagePortRef;
typedef CFDataRef (*CFMessagePortCallBack)(CFMessagePortRef local, SInt32 msgid,
                                          CFDataRef data, void *info);
typedef void (*CFMessagePortInvalidationCallBack)(CFMessagePortRef port, void *info);
typedef struct {
    CFIndex version;
    void *info;
    const void *(*retain)(const void *info);
    void (*release)(const void *info);
    CFStringRef (*copyDescription)(const void *info);
} CFMessagePortContext;

enum {
    kCFMessagePortSuccess = 0,
    kCFMessagePortSendTimeout = -1,
    kCFMessagePortReceiveTimeout = -2,
    kCFMessagePortIsInvalid = -3,
    kCFMessagePortTransportError = -4,
    kCFMessagePortBecameInvalidError = -5,
};

CFTypeID CFMessagePortGetTypeID(void);
CFMessagePortRef CFMessagePortCreateLocal(CFAllocatorRef allocator, CFStringRef name,
                                          CFMessagePortCallBack callout,
                                          CFMessagePortContext *context, Boolean *shouldFreeInfo);
CFMessagePortRef CFMessagePortCreateRemote(CFAllocatorRef allocator, CFStringRef name);
Boolean CFMessagePortIsRemote(CFMessagePortRef port);
CFStringRef CFMessagePortGetName(CFMessagePortRef port);
void CFMessagePortGetContext(CFMessagePortRef port, CFMessagePortContext *context);
Boolean CFMessagePortIsValid(CFMessagePortRef port);
void CFMessagePortInvalidate(CFMessagePortRef port);
void CFMessagePortSetInvalidationCallBack(CFMessagePortRef port,
                                          CFMessagePortInvalidationCallBack callout);
SInt32 CFMessagePortSendRequest(CFMessagePortRef remote, SInt32 msgid, CFDataRef data,
                                CFTimeInterval sendTimeout, CFTimeInterval rcvTimeout,
                                CFStringRef replyMode, CFDataRef *returnData);
CFRunLoopSourceRef CFMessagePortCreateRunLoopSource(CFAllocatorRef allocator,
                                                     CFMessagePortRef local, CFIndex order);
void CFMessagePortSetDispatchQueue(CFMessagePortRef port, void *queue);

#ifdef __cplusplus
}
#endif
