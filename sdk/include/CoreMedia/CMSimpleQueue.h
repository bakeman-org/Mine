/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreMedia/CoreMedia.h>

typedef struct opaqueCMSimpleQueue *CMSimpleQueueRef;
enum {
    kCMSimpleQueueError_AllocationFailed=-12770,
    kCMSimpleQueueError_RequiredParameterMissing=-12771,
    kCMSimpleQueueError_ParameterOutOfRange=-12772,
    kCMSimpleQueueError_QueueIsFull=-12773
};

#ifdef __cplusplus
extern "C" {
#endif
CFTypeID CMSimpleQueueGetTypeID(void);
OSStatus CMSimpleQueueCreate(CFAllocatorRef,int32_t capacity,CMSimpleQueueRef *);
OSStatus CMSimpleQueueEnqueue(CMSimpleQueueRef,const void *);
const void *CMSimpleQueueDequeue(CMSimpleQueueRef);
const void *CMSimpleQueueGetHead(CMSimpleQueueRef);
OSStatus CMSimpleQueueReset(CMSimpleQueueRef);
int32_t CMSimpleQueueGetCapacity(CMSimpleQueueRef);
int32_t CMSimpleQueueGetCount(CMSimpleQueueRef);
static inline float CMSimpleQueueGetFullness(CMSimpleQueueRef queue) {
    int32_t capacity=CMSimpleQueueGetCapacity(queue);
    return capacity ? (float)CMSimpleQueueGetCount(queue)/capacity : 0;
}
#ifdef __cplusplus
}
#endif
