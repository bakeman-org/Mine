/* SPDX-License-Identifier: MIT */
#import <CoreMedia/CoreMedia.h>
#import <Foundation/Foundation.h>
#include <mach/mach_time.h>
#include <limits.h>
#include <math.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>

const CFStringRef kCMMemoryPoolOption_AgeOutPeriod = CFSTR("AgeOutPeriod");

typedef struct {
    void *mapping;
    size_t mappedSize;
    uint64_t returnedAt;
} PoolBlock;

typedef struct { size_t size, roundedSize; } PoolAllocation;

@interface MineCMMemoryPoolState : NSObject {
@public
    pthread_mutex_t lock;
    BOOL locked, invalidated;
    uint64_t age;
    PoolBlock cached[16];
    size_t count,cachedBytes;
}
@end

static const size_t page = 4096;
static const size_t cacheLimit = 64u * 1024u * 1024u;

static PoolBlock takeCachedBlock(MineCMMemoryPoolState *state, size_t index) {
    PoolBlock block=state->cached[index];
    state->cached[index]=state->cached[--state->count];
    state->cachedBytes-=block.mappedSize;
    return block;
}

static void discard(MineCMMemoryPoolState *state, BOOL all, uint64_t now) {
    for (size_t index=0; index<state->count;) {
        PoolBlock block=state->cached[index];
        if (all || now-block.returnedAt>=state->age) {
            block=takeCachedBlock(state,index);
            munmap(block.mapping,block.mappedSize);
        } else {
            ++index;
        }
    }
}

@implementation MineCMMemoryPoolState
- (instancetype)init {
    if ((self=[super init])) {
        if (pthread_mutex_init(&lock,NULL)) { [self release]; return nil; }
        locked=YES;
    }
    return self;
}
- (void)dealloc {
    discard(self,YES,0);
    if (locked) pthread_mutex_destroy(&lock);
    [super dealloc];
}
@end

static const void *retainState(const void *state) { return [(id)state retain]; }
static void releaseState(const void *state) { [(id)state release]; }

static CFIndex pageSize(CFIndex size,CFOptionFlags hint,void *context) {
    (void)hint; (void)context;
    // Mine's guest runtime requires 4 KiB pages.
    return size>0 && (size_t)size<=LONG_MAX-2*page ? ((size_t)size+page-1)&~(page-1) : 0;
}

static void *allocate(CFIndex size,CFOptionFlags hint,void *context) {
    size_t roundedSize=pageSize(size,hint,context);
    if (!roundedSize) return NULL;
    size_t mappedSize=roundedSize+page;
    MineCMMemoryPoolState *state=context;
    void *mapping=NULL;
    pthread_mutex_lock(&state->lock);
    discard(state,NO,mach_absolute_time());
    for (size_t index=0; index<state->count; ++index) {
        if (state->cached[index].mappedSize==mappedSize) {
            mapping=takeCachedBlock(state,index).mapping;
            break;
        }
    }
    pthread_mutex_unlock(&state->lock);
    if (!mapping) {
        mapping=mmap(NULL,mappedSize,PROT_READ|PROT_WRITE,MAP_PRIVATE|MAP_ANON,-1,0);
        if (mapping==MAP_FAILED) return NULL;
    }
    // The metadata lives in the prefix page and client bytes start on a page boundary.
    PoolAllocation *allocation=mapping;
    *allocation=(PoolAllocation){.size=(size_t)size,.roundedSize=roundedSize};
    return (char *)mapping+page;
}

static void deallocate(void *pointer,void *context) {
    MineCMMemoryPoolState *state=context;
    PoolAllocation *allocation=(void *)((char *)pointer-page);
    PoolBlock block={.mapping=allocation,.mappedSize=allocation->roundedSize+page};
    pthread_mutex_lock(&state->lock);
    uint64_t now=mach_absolute_time();
    discard(state,NO,now);
    BOOL cache=!state->invalidated && state->age && state->count<sizeof(state->cached)/sizeof(*state->cached) &&
               block.mappedSize<=cacheLimit-state->cachedBytes;
    if (cache) {
        block.returnedAt=now;
        state->cached[state->count++]=block;
        state->cachedBytes+=block.mappedSize;
    }
    pthread_mutex_unlock(&state->lock);
    if (!cache) munmap(block.mapping,block.mappedSize);
}

static void *reallocate(void *pointer,CFIndex size,CFOptionFlags hint,void *context) {
    PoolAllocation *allocation=(void *)((char *)pointer-page);
    if ((size_t)size<=allocation->roundedSize) { allocation->size=(size_t)size;return pointer; }
    void *replacement=allocate(size,hint,context);
    if (!replacement) return NULL;
    memcpy(replacement,pointer,allocation->size);
    deallocate(pointer,context);
    return replacement;
}

@interface MineCMMemoryPool : NSObject {
@public
    CFAllocatorRef allocator;
    MineCMMemoryPoolState *state; // Owned by allocator's context.
}
@end
@implementation MineCMMemoryPool
- (void)dealloc {
    CMMemoryPoolInvalidate((CMMemoryPoolRef)self);
    CFRelease(allocator);
    [super dealloc];
}
@end

CMMemoryPoolRef CMMemoryPoolCreate(CFDictionaryRef options) {
    if (options && ![(id)options isKindOfClass:NSDictionary.class]) return NULL;
    id age=[(NSDictionary *)options objectForKey:(id)kCMMemoryPoolOption_AgeOutPeriod];
    if (age && ![age isKindOfClass:NSNumber.class]) return NULL;
    double seconds=age ? [age doubleValue] : 0.5;
    mach_timebase_info_data_t timebase;
    if (mach_timebase_info(&timebase) || !timebase.numer || !isfinite(seconds) || seconds<0) return NULL;
    double ticks=seconds*1000000000.0*timebase.denom/timebase.numer;
    if (ticks>=(double)UINT64_MAX) return NULL;
    MineCMMemoryPool *pool=[MineCMMemoryPool new];
    if (!pool) return NULL;
    MineCMMemoryPoolState *state=[MineCMMemoryPoolState new];
    if (!state) { [pool release]; return NULL; }
    state->age=(uint64_t)ticks;
    CFAllocatorContext context={.info=state,.retain=retainState,.release=releaseState,
        .allocate=allocate,.reallocate=reallocate,.deallocate=deallocate,.preferredSize=pageSize};
    pool->allocator=CFAllocatorCreate(NULL,&context);
    if (pool->allocator) pool->state=state;
    [state release];
    if (!pool->allocator) { [pool release]; return NULL; }
    return (CMMemoryPoolRef)pool;
}

static MineCMMemoryPool *poolObject(CMMemoryPoolRef pool) {
    return [(id)pool isKindOfClass:MineCMMemoryPool.class] ? (MineCMMemoryPool *)pool : nil;
}
CFTypeID CMMemoryPoolGetTypeID(void) { return (CFTypeID)MineCMMemoryPool.class; }
CFAllocatorRef CMMemoryPoolGetAllocator(CMMemoryPoolRef value) {
    MineCMMemoryPool *pool=poolObject(value);
    return pool ? pool->allocator : NULL;
}
void CMMemoryPoolFlush(CMMemoryPoolRef value) {
    MineCMMemoryPool *pool=poolObject(value);
    if (!pool || !pool->state) return;
    pthread_mutex_lock(&pool->state->lock);
    discard(pool->state,YES,0);
    pthread_mutex_unlock(&pool->state->lock);
}
void CMMemoryPoolInvalidate(CMMemoryPoolRef value) {
    MineCMMemoryPool *pool=poolObject(value);
    if (!pool || !pool->state) return;
    pthread_mutex_lock(&pool->state->lock);
    pool->state->invalidated=YES;
    discard(pool->state,YES,0);
    pthread_mutex_unlock(&pool->state->lock);
}
