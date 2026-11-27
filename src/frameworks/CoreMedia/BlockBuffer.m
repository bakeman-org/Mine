/* SPDX-License-Identifier: MIT */
#import <CoreMedia/CoreMedia.h>
#import <Foundation/NSArray.h>
#import <Foundation/NSSet.h>
#include <stdlib.h>
#include <string.h>
#include <limits.h>

_Static_assert(sizeof(CMBlockBufferCustomBlockSource) == 28 &&
               offsetof(CMBlockBufferCustomBlockSource, AllocateBlock) == 4 &&
               offsetof(CMBlockBufferCustomBlockSource, refCon) == 20, "Core Media LP64 callback ABI");

@interface MineCMMemory : NSObject {
@public
    void *bytes;
    size_t capacity;
    CFAllocatorRef allocator;
    CMBlockBufferCustomBlockSource source;
    BOOL custom, allocating;
}
@end
@implementation MineCMMemory
- (void)dealloc {
    if (bytes) {
        if (!custom) CFAllocatorDeallocate(allocator, bytes);
        else if (source.FreeBlock) source.FreeBlock(source.refCon, bytes, capacity);
    }
    CFRelease(allocator);
    [super dealloc];
}
@end

typedef struct {
    id owner; // Immutable backing owner; a retained memory block or another block buffer.
    size_t start, offset, length;
    BOOL reference;
} Segment;

@interface MineCMBlock : NSObject {
@public
    Segment first, *segments;
    CFAllocatorRef structureAllocator;
    size_t count, capacity, length;
    BOOL hasReferences;
}
@end
@implementation MineCMBlock
- (void)dealloc {
    for (size_t i = 0; i < count; ++i) [segments[i].owner release];
    if (segments != &first) CFAllocatorDeallocate(structureAllocator, segments);
    CFRelease(structureAllocator);
    [super dealloc];
}
@end

static BOOL validAllocator(CFAllocatorRef a) {
    return !a || a == kCFAllocatorSystemDefault || a == kCFAllocatorMalloc || a == kCFAllocatorMallocZone;
}
static MineCMBlock *blockObject(CMBlockBufferRef value) {
    return [(id)value isKindOfClass:MineCMBlock.class] ? (id)value : nil;
}
static OSStatus reserve(MineCMBlock *b, size_t wanted) {
    if (wanted <= b->capacity) return 0;
    if (!b->segments && wanted == 1) {
        b->segments = &b->first;
        b->capacity = 1;
        return 0;
    }
    if (wanted > LONG_MAX / sizeof(Segment)) return kCMBlockBufferStructureAllocationFailedErr;
    size_t size = b->capacity && b->capacity <= LONG_MAX / sizeof(Segment) / 2 ? b->capacity * 2 : 4;
    if (size < wanted) size = wanted;
    Segment *old = b->segments == &b->first ? NULL : b->segments;
    Segment *storage = CFAllocatorReallocate(b->structureAllocator, old, size * sizeof(Segment), 0);
    if (!storage) return kCMBlockBufferStructureAllocationFailedErr;
    if (b->segments == &b->first && b->count) storage[0] = b->first;
    b->segments = storage;
    b->capacity = size;
    return 0;
}
static OSStatus append(MineCMBlock *b, Segment item) {
    @synchronized(b) {
        if (item.length > SIZE_MAX - b->length) return kCMBlockBufferBadLengthParameterErr;
        OSStatus status = reserve(b, b->count + 1);
        if (status) return status;
        item.start = b->length;
        [item.owner retain];
        b->segments[b->count++] = item;
        b->length += item.length;
        if (item.reference) b->hasReferences = YES;
        return 0;
    }
}
static OSStatus ensure(MineCMMemory *m) {
    @synchronized(m) {
        if (m->bytes) return 0;
        if (m->allocating) return kCMBlockBufferUnallocatedBlockErr;
        m->allocating = YES;
        @try {
            if (m->custom) {
                if (!m->source.AllocateBlock) return kCMBlockBufferBadCustomBlockSourceErr;
                m->bytes = m->source.AllocateBlock(m->source.refCon, m->capacity);
            } else if (m->capacity <= LONG_MAX) {
                m->bytes = CFAllocatorAllocate(m->allocator, m->capacity, 0);
            }
        } @finally { m->allocating = NO; }
        return m->bytes ? 0 : kCMBlockBufferBlockAllocationFailedErr;
    }
}

CFTypeID CMBlockBufferGetTypeID(void) { return (CFTypeID)MineCMBlock.class; }
OSStatus CMBlockBufferCreateEmpty(CFAllocatorRef allocator, uint32_t hint, CMBlockBufferFlags flags, CMBlockBufferRef *out) {
    if (!out) return kCMBlockBufferBadPointerParameterErr;
    *out = NULL;
    if (!validAllocator(allocator) || flags & ~15u) return kCMBlockBufferBadPointerParameterErr;
    MineCMBlock *b = [MineCMBlock new];
    if (!b) return kCMBlockBufferStructureAllocationFailedErr;
    b->structureAllocator = (CFAllocatorRef)CFRetain(allocator ?: CFAllocatorGetDefault());
    OSStatus status = reserve(b, hint);
    if (status) { [b release]; return status; }
    *out = (CMBlockBufferRef)b;
    return 0;
}
OSStatus CMBlockBufferAppendMemoryBlock(CMBlockBufferRef value, void *bytes, size_t capacity, CFAllocatorRef allocator,
                                        const CMBlockBufferCustomBlockSource *custom, size_t offset, size_t length,
                                        CMBlockBufferFlags flags) {
    MineCMBlock *b = blockObject(value);
    if (!b || flags & ~15u || (!custom && allocator && CFGetTypeID(allocator) != CFAllocatorGetTypeID()))
        return kCMBlockBufferBadPointerParameterErr;
    if (!capacity || length > capacity) return kCMBlockBufferBadLengthParameterErr;
    if (offset > capacity) return kCMBlockBufferBadOffsetParameterErr;
    if (length > capacity - offset) return kCMBlockBufferBadLengthParameterErr;
    if (custom && (custom->version || (!bytes && !custom->AllocateBlock))) return kCMBlockBufferBadCustomBlockSourceErr;
    MineCMMemory *m = [MineCMMemory new];
    if (!m) return kCMBlockBufferStructureAllocationFailedErr;
    m->capacity = capacity;
    if (custom) { m->custom = YES; m->source = *custom; }
    else m->allocator = (CFAllocatorRef)CFRetain(allocator ?: CFAllocatorGetDefault());
    OSStatus status = 0;
    if (bytes) m->bytes = bytes;
    else if (flags & kCMBlockBufferAssureMemoryNowFlag) status = ensure(m);
    if (!status) status = append(b, (Segment){.owner=m, .offset=offset, .length=length});
    // An unsuccessful append has not taken ownership of supplied memory.
    if (status && bytes) m->bytes = NULL;
    [m release];
    return status;
}
OSStatus CMBlockBufferCreateWithMemoryBlock(CFAllocatorRef a, void *m, size_t capacity, CFAllocatorRef allocator,
                                            const CMBlockBufferCustomBlockSource *custom, size_t offset, size_t length,
                                            CMBlockBufferFlags flags, CMBlockBufferRef *out) {
    OSStatus status = CMBlockBufferCreateEmpty(a, 1, flags, out);
    if (status) return status;
    status = CMBlockBufferAppendMemoryBlock(*out, m, capacity, allocator, custom, offset, length, flags);
    if (status) { CFRelease(*out); *out = NULL; }
    return status;
}
size_t CMBlockBufferGetDataLength(CMBlockBufferRef value) {
    MineCMBlock *b = blockObject(value);
    if (!b) return 0;
    @synchronized(b) { return b->length; }
}
Boolean CMBlockBufferIsEmpty(CMBlockBufferRef value) {
    MineCMBlock *b = blockObject(value);
    if (!b) return 0;
    @synchronized(b) { return !b->count; }
}
// Descriptors are append-only. Parent ownership protects returned owners, including through nested views.
static OSStatus segmentAt(MineCMBlock *b, size_t offset, Segment *out) {
    @synchronized(b) {
        if (!b->count) return kCMBlockBufferEmptyBBufErr;
        if (offset >= b->length) return kCMBlockBufferBadOffsetParameterErr;
        size_t lo = 0, hi = b->count;
        while (lo < hi) {
            size_t mid = lo + (hi - lo) / 2;
            Segment item = b->segments[mid];
            if (item.start + item.length <= offset) lo = mid + 1;
            else hi = mid;
        }
        *out = b->segments[lo];
        return 0;
    }
}
static OSStatus leafAt(MineCMBlock *b, size_t offset, Segment *out) {
    size_t available = SIZE_MAX;
    for (;;) {
        Segment item;
        OSStatus status = segmentAt(b, offset, &item);
        if (status) return status;
        size_t skip = offset - item.start;
        if (item.length - skip < available) available = item.length - skip;
        offset = item.offset + skip;
        if (!item.reference) {
            *out = (Segment){.owner=item.owner, .offset=offset, .length=available};
            return 0;
        }
        b = item.owner;
    }
}
static OSStatus runAt(MineCMBlock *b, size_t offset, size_t total, Segment *out) {
    OSStatus status = leafAt(b, offset, out);
    if (status) return status;
    while (out->length < total - offset) {
        Segment next;
        if (leafAt(b, offset + out->length, &next) || next.owner != out->owner ||
            next.offset != out->offset + out->length) break;
        out->length += next.length;
    }
    return 0;
}
// Retained reference edges must stay acyclic, including views into future appends.
static BOOL reaches(MineCMBlock *source, MineCMBlock *destination) {
    if (source == destination) return YES;
    if (!source->hasReferences) return NO; // Reference additions are serialized by the caller.
    @autoreleasepool {
        NSMutableArray *queue = [NSMutableArray arrayWithObject:source];
        NSMutableSet *seen = [NSMutableSet setWithObject:source];
        for (NSUInteger i = 0; i < queue.count; ++i) {
            MineCMBlock *next = [queue objectAtIndex:i];
            @synchronized(next) {
                for (size_t k = 0; k < next->count; ++k) {
                    Segment s = next->segments[k];
                    if (!s.reference) continue;
                    if (s.owner == destination) return YES;
                    if (![seen containsObject:s.owner]) { [seen addObject:s.owner]; [queue addObject:s.owner]; }
                }
            }
        }
    }
    return NO;
}
OSStatus CMBlockBufferAppendBufferReference(CMBlockBufferRef value, CMBlockBufferRef reference,
                                           size_t offset, size_t length, CMBlockBufferFlags flags) {
    MineCMBlock *b = blockObject(value), *target = blockObject(reference);
    if (!b || !target || b == target || flags & ~15u) return kCMBlockBufferBadPointerParameterErr;
    size_t total = CMBlockBufferGetDataLength(reference);
    if (!length && offset < total) length = total - offset;
    if (length > SIZE_MAX - offset) return kCMBlockBufferBadLengthParameterErr;
    if (!(flags & kCMBlockBufferPermitEmptyReferenceFlag)) {
        if (CMBlockBufferIsEmpty(reference)) return kCMBlockBufferEmptyBBufErr;
        if (offset > total) return kCMBlockBufferBadOffsetParameterErr;
        if (length > total - offset) return kCMBlockBufferBadLengthParameterErr;
    }
    Segment item = {.owner=target, .offset=offset, .length=length, .reference=YES};
    if (length && !(flags & kCMBlockBufferDontOptimizeDepthFlag)) {
        while (item.reference) {
            Segment child;
            if (segmentAt(item.owner, item.offset, &child)) break;
            size_t skip = item.offset - child.start;
            if (length > child.length - skip) break;
            item.owner = child.owner;
            item.offset = child.offset + skip;
            item.reference = child.reference;
        }
    }
    if (!item.reference) return append(b, item);
    @synchronized(MineCMBlock.class) {
        if (reaches(item.owner, b)) return kCMBlockBufferBadPointerParameterErr;
        return append(b, item);
    }
}
OSStatus CMBlockBufferCreateWithBufferReference(CFAllocatorRef allocator, CMBlockBufferRef source, size_t offset,
                                                size_t length, CMBlockBufferFlags flags, CMBlockBufferRef *out) {
    OSStatus status = CMBlockBufferCreateEmpty(allocator, 1, flags, out);
    if (status) return status;
    status = CMBlockBufferAppendBufferReference(*out, source, offset, length, flags);
    if (status) { CFRelease(*out); *out = NULL; }
    return status;
}
OSStatus CMBlockBufferAssureBlockMemory(CMBlockBufferRef value) {
    MineCMBlock *b = blockObject(value);
    if (!b) return kCMBlockBufferBadPointerParameterErr;
    size_t count;
    @synchronized(b) { count = b->count; }
    if (!count) return kCMBlockBufferEmptyBBufErr;
    for (size_t i = 0; i < count; ++i) {
        Segment s;
        @synchronized(b) { s = b->segments[i]; }
        if (!s.length && !s.reference) {
            OSStatus status = ensure(s.owner);
            if (status) return status;
        }
    }
    size_t total = CMBlockBufferGetDataLength(value);
    for (size_t offset = 0; offset < total;) {
        Segment s;
        OSStatus status = leafAt(b, offset, &s);
        if (!status) status = ensure(s.owner);
        if (status) return status;
        offset += s.length;
    }
    return 0;
}
Boolean CMBlockBufferIsRangeContiguous(CMBlockBufferRef value, size_t offset, size_t length) {
    MineCMBlock *b = blockObject(value);
    size_t total = CMBlockBufferGetDataLength(value);
    if (!b || offset >= total || length > total - offset) return 0;
    Segment s;
    return !runAt(b, offset, total, &s) && s.length >= (length ?: total-offset);
}
OSStatus CMBlockBufferGetDataPointer(CMBlockBufferRef value, size_t offset, size_t *available, size_t *length, char **out) {
    MineCMBlock *b = blockObject(value);
    if (out) *out = NULL;
    if (available) *available = 0;
    size_t total = CMBlockBufferGetDataLength(value);
    if (length) *length = total;
    if (!b) return kCMBlockBufferBadPointerParameterErr;
    Segment s;
    OSStatus status = runAt(b, offset, total, &s);
    if (status) return status;
    MineCMMemory *m = s.owner;
    @synchronized(m) {
        if (!m->bytes) {
            // Mine's default-allocator callers can request writable storage on first access.
            if (m->custom || m->allocator == kCFAllocatorNull) return kCMBlockBufferUnallocatedBlockErr;
            status = ensure(m);
            if (status) return status;
        }
        if (out) *out = (char *)m->bytes + s.offset;
    }
    if (available) *available = s.length;
    return 0;
}
OSStatus CMBlockBufferCopyDataBytes(CMBlockBufferRef value, size_t offset, size_t length, void *out) {
    if (!out || !blockObject(value)) return kCMBlockBufferBadPointerParameterErr;
    size_t total = CMBlockBufferGetDataLength(value);
    if (offset > total) return kCMBlockBufferBadOffsetParameterErr;
    if (!length || length > total - offset) return kCMBlockBufferBadLengthParameterErr;
    while (length) {
        size_t available;
        char *data;
        OSStatus status = CMBlockBufferGetDataPointer(value, offset, &available, NULL, &data);
        if (status) return status;
        size_t chunk = available < length ? available : length;
        memmove(out, data, chunk);
        out = (char *)out + chunk;
        offset += chunk;
        length -= chunk;
    }
    return 0;
}
OSStatus CMBlockBufferAccessDataBytes(CMBlockBufferRef value, size_t offset, size_t length, void *temporary, char **out) {
    if (!out) return kCMBlockBufferBadPointerParameterErr;
    *out = NULL;
    if (!blockObject(value)) return kCMBlockBufferBadPointerParameterErr;
    size_t total = CMBlockBufferGetDataLength(value);
    if (offset > total) return kCMBlockBufferBadOffsetParameterErr;
    if (!length || length > total - offset) return kCMBlockBufferBadLengthParameterErr;
    char *data;
    size_t available;
    OSStatus status = CMBlockBufferGetDataPointer(value, offset, &available, NULL, &data);
    if (status) return status;
    if (length <= available) { *out = data; return 0; }
    if (!temporary) return kCMBlockBufferBadPointerParameterErr;
    status = CMBlockBufferCopyDataBytes(value, offset, length, temporary);
    if (!status) *out = temporary;
    return status;
}
OSStatus CMBlockBufferCreateContiguous(CFAllocatorRef allocator, CMBlockBufferRef source, CFAllocatorRef blockAllocator,
                                       const CMBlockBufferCustomBlockSource *custom, size_t offset, size_t length,
                                       CMBlockBufferFlags flags, CMBlockBufferRef *out) {
    if (!out) return kCMBlockBufferBadPointerParameterErr;
    *out = NULL;
    if (!blockObject(source)) return kCMBlockBufferBadPointerParameterErr;
    if (CMBlockBufferIsEmpty(source)) return kCMBlockBufferEmptyBBufErr;
    size_t total = CMBlockBufferGetDataLength(source);
    if (offset >= total) return kCMBlockBufferBadOffsetParameterErr;
    if (!length) length = total - offset;
    if (length > total - offset) return kCMBlockBufferBadLengthParameterErr;
    if (!(flags & kCMBlockBufferAlwaysCopyDataFlag) && CMBlockBufferIsRangeContiguous(source, offset, length))
        return CMBlockBufferCreateWithBufferReference(allocator, source, offset, length, flags, out);
    OSStatus status = CMBlockBufferCreateWithMemoryBlock(allocator, NULL, length, blockAllocator, custom, 0, length,
                                                        flags | kCMBlockBufferAssureMemoryNowFlag, out);
    if (status) return status;
    char *data;
    status = CMBlockBufferGetDataPointer(*out, 0, NULL, NULL, &data);
    if (!status) status = CMBlockBufferCopyDataBytes(source, offset, length, data);
    if (status) { CFRelease(*out); *out = NULL; }
    return status;
}
static OSStatus writeBytes(CMBlockBufferRef value, size_t offset, size_t length, const char *data, char fill) {
    if (!blockObject(value)) return kCMBlockBufferBadPointerParameterErr;
    size_t total = CMBlockBufferGetDataLength(value);
    if (offset > total) return kCMBlockBufferBadOffsetParameterErr;
    if (!data && !length) length = total - offset;
    if (length > total - offset) return kCMBlockBufferBadLengthParameterErr;
    OSStatus status = CMBlockBufferAssureBlockMemory(value);
    if (status) return status;
    while (length) {
        size_t available;
        char *target;
        status = CMBlockBufferGetDataPointer(value, offset, &available, NULL, &target);
        if (status) return status;
        size_t chunk = available < length ? available : length;
        if (data) { memmove(target, data, chunk); data += chunk; }
        else memset(target, fill, chunk);
        offset += chunk;
        length -= chunk;
    }
    return 0;
}
OSStatus CMBlockBufferReplaceDataBytes(const void *data, CMBlockBufferRef value, size_t offset, size_t length) {
    return data ? writeBytes(value, offset, length, data, 0) : kCMBlockBufferBadPointerParameterErr;
}
OSStatus CMBlockBufferFillDataBytes(char fill, CMBlockBufferRef value, size_t offset, size_t length) {
    return writeBytes(value, offset, length, NULL, fill);
}

