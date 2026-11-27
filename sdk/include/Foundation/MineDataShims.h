/* SPDX-License-Identifier: MIT -- real existing Foundation/System operations for the Swift Data source. */
#pragma once
#import <Foundation/Foundation.h>
#include <stdlib.h>
#include <string.h>
#include <malloc/malloc.h>
#include <sys/mman.h>
#include <unistd.h>
#ifdef __cplusplus
extern "C" {
#endif
typedef void (^MineDataDeallocator)(void * _Nonnull, NSInteger);
extern const MineDataDeallocator _Nonnull MineDataDeallocatorVM;
extern const MineDataDeallocator _Nonnull MineDataDeallocatorUnmap;
extern const MineDataDeallocator _Nonnull MineDataDeallocatorFree;
_Bool MineDataIsCompact(NSData * _Nonnull);
NSInteger MineDataPageSize(void);
NSInteger MineDataRoundDown(NSInteger);
NSInteger MineDataRoundUp(NSInteger);
void MineDataCopyPages(const void * _Nonnull, void * _Nonnull, NSInteger);
_Bool MineDataWrite(NSData * _Nonnull, NSURL * _Nonnull, NSDataWritingOptions, NSError * _Nullable * _Nullable);
#ifdef __cplusplus
}
#endif

/* A synchronous scoped buffer used by the source Data generic sequence paths. */
#include <pthread.h>
typedef struct {
    void * _Nonnull memory;
    NSInteger capacity;
    _Bool onStack;
} _ConditionalAllocationBuffer;
static inline _Bool _resizeConditionalAllocationBuffer(_ConditionalAllocationBuffer * _Nonnull buffer, NSInteger requested) {
    NSInteger capacity=(NSInteger)malloc_good_size((size_t)requested);
    if (capacity<=buffer->capacity) return 1;
    void *memory=buffer->onStack?malloc((size_t)capacity):realloc(buffer->memory,(size_t)capacity);
    if (!memory) return 0;
    if (buffer->onStack) memcpy(memory,buffer->memory,(size_t)buffer->capacity);
    buffer->memory=memory;buffer->capacity=capacity;buffer->onStack=0;
    return 1;
}
static inline _Bool _withStackOrHeapBuffer(NSInteger requested, void (__attribute__((noescape)) ^ _Nonnull apply)(_ConditionalAllocationBuffer * _Nonnull)) {
    _ConditionalAllocationBuffer buffer;
    buffer.capacity=(NSInteger)malloc_good_size((size_t)requested);
    buffer.onStack=buffer.capacity<(pthread_main_np()?2048:512);
    buffer.memory=buffer.onStack?__builtin_alloca((size_t)buffer.capacity):malloc((size_t)buffer.capacity);
    if (!buffer.memory) return 0;
    apply(&buffer);
    if (!buffer.onStack) free(buffer.memory);
    return 1;
}
