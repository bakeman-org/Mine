/* SPDX-License-Identifier: MIT */
#import <CoreMedia/CMSimpleQueue.h>
#import <Foundation/NSObjCRuntime.h>
#include <stdatomic.h>
#include <limits.h>

@interface MineCMSimpleQueue : NSObject {
@public
    CFAllocatorRef allocator;
    const void **elements;
    size_t ringSize;
    _Atomic size_t readIndex;
    _Atomic size_t writeIndex;
}
@end

@implementation MineCMSimpleQueue
- (void)dealloc {
    if (elements) CFAllocatorDeallocate(allocator,elements);
    CFRelease(allocator);
    [super dealloc];
}
@end

CFTypeID CMSimpleQueueGetTypeID(void) {
    return (CFTypeID)MineCMSimpleQueue.class;
}

OSStatus CMSimpleQueueCreate(CFAllocatorRef allocator,int32_t capacity,CMSimpleQueueRef *out) {
    if (!out) return kCMSimpleQueueError_RequiredParameterMissing;
    *out=NULL;
    if (capacity<=0) return kCMSimpleQueueError_ParameterOutOfRange;
    size_t slots=(size_t)capacity+1;
    if (slots>LONG_MAX/sizeof(void *)) return kCMSimpleQueueError_ParameterOutOfRange;

    MineCMSimpleQueue *queue=[MineCMSimpleQueue new];
    if (!queue) return kCMSimpleQueueError_AllocationFailed;
    queue->allocator=(CFAllocatorRef)CFRetain(allocator ? allocator : CFAllocatorGetDefault());
    queue->elements=CFAllocatorAllocate(queue->allocator,(CFIndex)(slots*sizeof(void *)),0);
    if (!queue->elements) {
        [queue release];
        return kCMSimpleQueueError_AllocationFailed;
    }
    queue->ringSize=slots;
    atomic_init(&queue->readIndex,0);
    atomic_init(&queue->writeIndex,0);
    *out=(CMSimpleQueueRef)queue;
    return 0;
}

static size_t nextIndex(MineCMSimpleQueue *queue,size_t index) {
    return index+1==queue->ringSize ? 0 : index+1;
}

/* Each cursor has one writer. Publishing it releases the slot to the other side. */
OSStatus CMSimpleQueueEnqueue(CMSimpleQueueRef value,const void *element) {
    if (!value || !element) return kCMSimpleQueueError_RequiredParameterMissing;
    MineCMSimpleQueue *queue=(MineCMSimpleQueue *)value;
    size_t write=atomic_load_explicit(&queue->writeIndex,memory_order_relaxed);
    size_t next=nextIndex(queue,write);
    if (next==atomic_load_explicit(&queue->readIndex,memory_order_acquire))
        return kCMSimpleQueueError_QueueIsFull;
    queue->elements[write]=element;
    atomic_store_explicit(&queue->writeIndex,next,memory_order_release);
    return 0;
}

static const void *head(MineCMSimpleQueue *queue,Boolean remove) {
    if (!queue) return NULL;
    size_t read=atomic_load_explicit(&queue->readIndex,memory_order_relaxed);
    if (read==atomic_load_explicit(&queue->writeIndex,memory_order_acquire)) return NULL;
    const void *element=queue->elements[read];
    if (remove) atomic_store_explicit(&queue->readIndex,nextIndex(queue,read),memory_order_release);
    return element;
}

const void *CMSimpleQueueDequeue(CMSimpleQueueRef value) {
    return head((MineCMSimpleQueue *)value,true);
}
const void *CMSimpleQueueGetHead(CMSimpleQueueRef value) {
    return head((MineCMSimpleQueue *)value,false);
}
OSStatus CMSimpleQueueReset(CMSimpleQueueRef value) {
    if (!value) return kCMSimpleQueueError_RequiredParameterMissing;
    MineCMSimpleQueue *queue=(MineCMSimpleQueue *)value;
    atomic_store_explicit(&queue->readIndex,0,memory_order_relaxed);
    atomic_store_explicit(&queue->writeIndex,0,memory_order_relaxed);
    return 0;
}
int32_t CMSimpleQueueGetCapacity(CMSimpleQueueRef value) {
    MineCMSimpleQueue *queue=(MineCMSimpleQueue *)value;
    return queue ? (int32_t)(queue->ringSize-1) : 0;
}
int32_t CMSimpleQueueGetCount(CMSimpleQueueRef value) {
    MineCMSimpleQueue *queue=(MineCMSimpleQueue *)value;
    if (!queue) return 0;
    size_t read=atomic_load_explicit(&queue->readIndex,memory_order_acquire);
    size_t write=atomic_load_explicit(&queue->writeIndex,memory_order_acquire);
    return (int32_t)(write>=read ? write-read : queue->ringSize-read+write);
}
