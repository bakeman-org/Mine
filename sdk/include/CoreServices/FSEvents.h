/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreFoundation/CoreFoundation.h>
#include <dispatch/dispatch.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct __FSEventStream *FSEventStreamRef;
typedef const struct __FSEventStream *ConstFSEventStreamRef;
typedef uint64_t FSEventStreamEventId;
typedef uint32_t FSEventStreamCreateFlags;
typedef uint32_t FSEventStreamEventFlags;
typedef void (*FSEventStreamCallback)(ConstFSEventStreamRef, void *, size_t, void *,
    const FSEventStreamEventFlags [], const FSEventStreamEventId []);
typedef struct {
    CFIndex version;
    void *info;
    const void *(*retain)(const void *);
    void (*release)(const void *);
    CFStringRef (*copyDescription)(const void *);
} FSEventStreamContext;

#define kFSEventStreamEventIdSinceNow UINT64_MAX
enum {
    kFSEventStreamCreateFlagNone = 0,
    kFSEventStreamCreateFlagUseCFTypes = 0x01,
    kFSEventStreamCreateFlagNoDefer = 0x02,
    kFSEventStreamCreateFlagWatchRoot = 0x04,
    kFSEventStreamCreateFlagIgnoreSelf = 0x08,
    kFSEventStreamCreateFlagFileEvents = 0x10,
};
enum {
    kFSEventStreamEventFlagNone = 0,
    kFSEventStreamEventFlagMustScanSubDirs = 0x01,
    kFSEventStreamEventFlagUserDropped = 0x02,
    kFSEventStreamEventFlagKernelDropped = 0x04,
    kFSEventStreamEventFlagRootChanged = 0x20,
    kFSEventStreamEventFlagUnmount = 0x80,
    kFSEventStreamEventFlagItemCreated = 0x100,
    kFSEventStreamEventFlagItemRemoved = 0x200,
    kFSEventStreamEventFlagItemInodeMetaMod = 0x400,
    kFSEventStreamEventFlagItemRenamed = 0x800,
    kFSEventStreamEventFlagItemModified = 0x1000,
    kFSEventStreamEventFlagItemIsFile = 0x10000,
    kFSEventStreamEventFlagItemIsDir = 0x20000,
    kFSEventStreamEventFlagItemIsSymlink = 0x40000,
};
FSEventStreamRef FSEventStreamCreate(CFAllocatorRef, FSEventStreamCallback, FSEventStreamContext *,
    CFArrayRef, FSEventStreamEventId, CFTimeInterval, FSEventStreamCreateFlags);
void FSEventStreamSetDispatchQueue(FSEventStreamRef, dispatch_queue_t);
void FSEventStreamScheduleWithRunLoop(FSEventStreamRef,CFRunLoopRef,CFStringRef);
void FSEventStreamUnscheduleFromRunLoop(FSEventStreamRef,CFRunLoopRef,CFStringRef);
Boolean FSEventStreamStart(FSEventStreamRef);
void FSEventStreamStop(FSEventStreamRef);
void FSEventStreamInvalidate(FSEventStreamRef);
void FSEventStreamRetain(FSEventStreamRef);
void FSEventStreamRelease(FSEventStreamRef);
void FSEventStreamFlushSync(FSEventStreamRef);
void FSEventStreamFlushAsync(FSEventStreamRef);
CFStringRef FSEventStreamCopyDescription(ConstFSEventStreamRef);
CFArrayRef FSEventStreamCopyPathsBeingWatched(ConstFSEventStreamRef);
dev_t FSEventStreamGetDeviceBeingWatched(ConstFSEventStreamRef);
FSEventStreamEventId FSEventStreamGetLatestEventId(ConstFSEventStreamRef);
FSEventStreamEventId FSEventsGetCurrentEventId(void);
void FSEventsPurgeEventsForDeviceUpToEventId(dev_t, FSEventStreamEventId);

#ifdef __cplusplus
}
#endif
