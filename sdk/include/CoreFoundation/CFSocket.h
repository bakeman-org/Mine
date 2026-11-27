/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreFoundation/CFData.h>
#include <CoreFoundation/CFRunLoop.h>
#ifdef __cplusplus
extern "C" {
#endif
typedef struct __CFSocket *CFSocketRef;
typedef int CFSocketNativeHandle;
typedef CFOptionFlags CFSocketCallBackType;
enum {
    kCFSocketSuccess=0, kCFSocketError=-1, kCFSocketTimeout=-2
};
enum {
    kCFSocketNoCallBack=0, kCFSocketReadCallBack=1, kCFSocketAcceptCallBack=2,
    kCFSocketDataCallBack=3, kCFSocketConnectCallBack=4, kCFSocketWriteCallBack=8
};
enum {
    kCFSocketAutomaticallyReenableReadCallBack=1,
    kCFSocketAutomaticallyReenableAcceptCallBack=2,
    kCFSocketAutomaticallyReenableDataCallBack=3,
    kCFSocketAutomaticallyReenableWriteCallBack=8,
    kCFSocketLeaveErrors=64, kCFSocketCloseOnInvalidate=128
};
typedef struct {
    CFIndex version;
    void *info;
    const void *(*retain)(const void *);
    void (*release)(const void *);
    CFStringRef (*copyDescription)(const void *);
} CFSocketContext;
typedef void (*CFSocketCallBack)(CFSocketRef, CFSocketCallBackType, CFDataRef, const void *, void *);
CFSocketRef CFSocketCreateWithNative(CFAllocatorRef, CFSocketNativeHandle, CFOptionFlags,
                                     CFSocketCallBack, const CFSocketContext *);
CFRunLoopSourceRef CFSocketCreateRunLoopSource(CFAllocatorRef, CFSocketRef, CFIndex);
void CFSocketInvalidate(CFSocketRef);
Boolean CFSocketIsValid(CFSocketRef);
CFSocketNativeHandle CFSocketGetNative(CFSocketRef);
CFOptionFlags CFSocketGetSocketFlags(CFSocketRef);
void CFSocketSetSocketFlags(CFSocketRef, CFOptionFlags);
void CFSocketDisableCallBacks(CFSocketRef, CFOptionFlags);
void CFSocketEnableCallBacks(CFSocketRef, CFOptionFlags);
#ifdef __cplusplus
}
#endif
