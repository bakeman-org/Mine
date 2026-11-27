/* SPDX-License-Identifier: MIT */
#import <Foundation/Foundation.h>
#import "CFPrivate.h"
#include <CoreFoundation/CFSet.h>
#include <CoreFoundation/CFArray.h>
#include <CoreFoundation/CFBase.h>
static const void *typeRetain(CFAllocatorRef allocator, const void *value) {
    (void)allocator;
    return CFRetain(value);
}
static void typeRelease(CFAllocatorRef allocator, const void *value) {
    (void)allocator;
    CFRelease(value);
}
const CFSetCallBacks kCFTypeSetCallBacks = {0, typeRetain, typeRelease, CFCopyDescription, CFEqual, CFHash};

/* A member can be an arbitrary pointer. Only the client's callbacks may retain,
 * compare, hash or release it. Foundation collections store the owning records. */
@interface MineCFSetMember : NSObject {
  @public
    const void *pointer;
    CFAllocatorRef allocator;
    CFSetReleaseCallBack drop;
}
@end
@implementation MineCFSetMember
- (void)dealloc {
    if (drop)
        drop(allocator, pointer);
    [super dealloc];
}
@end

@interface MineCFSet : NSMutableSet {
  @public
    CFSetCallBacks callbacks;
    CFAllocatorRef allocator;
    BOOL editable;
    NSMutableDictionary *buckets;
    NSMutableArray *members;
    unsigned long generation;
}
- (MineCFSetMember *)record:(const void *)pointer;
- (void)store:(const void *)pointer replace:(BOOL)replace insert:(BOOL)insert;
@end

@implementation MineCFSet
- (instancetype)init {
    if ((self = [super init])) {
        buckets = [NSMutableDictionary new];
        members = [NSMutableArray new];
        editable = YES;
    }
    return self;
}
- (NSNumber *)bucketFor:(const void *)pointer {
    if (callbacks.hash)
        return @(callbacks.hash(pointer));
    return callbacks.equal ? @0 : @((uintptr_t)pointer);
}
- (MineCFSetMember *)record:(const void *)pointer {
    for (MineCFSetMember *record in buckets[[self bucketFor:pointer]]) {
        if (record->pointer == pointer || (callbacks.equal && callbacks.equal(record->pointer, pointer)))
            return record;
    }
    return nil;
}
- (void)requireMutable {
    if (!editable)
        @throw [NSException exceptionWithName:NSInvalidArgumentException
                                       reason:@"Cannot mutate an immutable CFSet."
                                     userInfo:nil];
}
- (void)store:(const void *)pointer replace:(BOOL)replace insert:(BOOL)insert {
    [self requireMutable];
    MineCFSetMember *old = [self record:pointer];
    if ((old && !replace) || (!old && !insert) || (old && old->pointer == pointer))
        return;
    const void *held = callbacks.retain ? callbacks.retain(allocator, pointer) : pointer;
    MineCFSetMember *record = [[MineCFSetMember alloc] init];
    record->pointer = held;
    record->allocator = allocator;
    record->drop = callbacks.release;
    @try {
        NSNumber *index = [self bucketFor:held];
        NSMutableArray *bucket = buckets[index];
        if (!bucket) {
            bucket = [[NSMutableArray alloc] init];
            @try { buckets[index] = bucket; }
            @finally { [bucket release]; }
        }
        if (old) {
            NSUInteger position = [members indexOfObjectIdenticalTo:old];
            [members replaceObjectAtIndex:position withObject:record];
            NSUInteger slot = [bucket indexOfObjectIdenticalTo:old];
            [bucket replaceObjectAtIndex:slot withObject:record];
        } else {
            [bucket addObject:record];
            [members addObject:record];
        }
        generation++;
    } @finally {
        [record release];
    }
}
- (NSUInteger)count {
    return members.count;
}
- (id)anyObject {
    MineCFSetMember *first = members.firstObject;
    return first ? (id)first->pointer : nil;
}
- (id)member:(id)value {
    MineCFSetMember *found = [self record:value];
    return found ? (id)found->pointer : nil;
}
- (BOOL)containsObject:(id)value {
    return [self record:value] != nil;
}
- (void)addObject:(id)value {
    [self store:value replace:NO insert:YES];
}
- (void)removeObject:(id)value {
    [self requireMutable];
    MineCFSetMember *record = [self record:value];
    if (!record)
        return;
    NSNumber *key = [self bucketFor:record->pointer];
    NSMutableArray *bucket = buckets[key];
    [members removeObjectAtIndex:[members indexOfObjectIdenticalTo:record]];
    [bucket removeObjectAtIndex:[bucket indexOfObjectIdenticalTo:record]];
    if (!bucket.count)
        [buckets removeObjectForKey:key];
    generation++;
}
- (void)removeAllObjects {
    [self requireMutable];
    [buckets removeAllObjects];
    [members removeAllObjects];
    generation++;
}
- (NSArray *)allObjects {
    CFArrayCallBacks arrayCallbacks = {0, callbacks.retain, callbacks.release, callbacks.copyDescription,
                                       callbacks.equal};
    CFMutableArrayRef array = CFArrayCreateMutable(allocator, members.count, &arrayCallbacks);
    for (MineCFSetMember *record in members)
        CFArrayAppendValue(array, record->pointer);
    CFArrayRef copy = CFArrayCreateCopy(allocator, array);
    CFRelease(array);
    return [(id)copy autorelease];
}
- (NSEnumerator *)objectEnumerator {
    return [self.allObjects objectEnumerator];
}
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)state
                                  objects:(id[])buffer
                                    count:(NSUInteger)capacity {
    NSUInteger i = state->state, count = members.count;
    NSUInteger n = i < count ? count - i : 0;
    if (n > capacity) n = capacity;
    for (NSUInteger k = 0; k < n; k++) {
        MineCFSetMember *record = members[i + k];
        buffer[k] = (id)record->pointer;
    }
    state->state = i + n;
    state->mutationsPtr = &generation;
    state->itemsPtr = buffer;
    return n;
}
- (id)copyWithZone:(NSZone *)zone {
    (void)zone;
    return (id)CFSetCreateCopy(allocator, (CFSetRef)self);
}
- (id)mutableCopyWithZone:(NSZone *)zone {
    (void)zone;
    return (id)CFSetCreateMutableCopy(allocator, 0, (CFSetRef)self);
}
- (void)dealloc {
    [buckets release];
    [members release];
    [super dealloc];
}
@end

CFMutableSetRef CFSetCreateMutable(CFAllocatorRef allocator, CFIndex capacity,
                                   const CFSetCallBacks *callbacks) {
    if (!mineCFSystemAllocator(allocator) || capacity < 0 || (callbacks && callbacks->version))
        return NULL;
    MineCFSet *set = [MineCFSet new];
    set->allocator = allocator ? allocator : CFAllocatorGetDefault();
    if (callbacks)
        set->callbacks = *callbacks;
    return (CFMutableSetRef)set;
}
CFSetRef CFSetCreate(CFAllocatorRef allocator, const void **values, CFIndex count,
                     const CFSetCallBacks *callbacks) {
    if (count < 0 || (count && !values))
        return NULL;
    MineCFSet *set = (id)CFSetCreateMutable(allocator, count, callbacks);
    if (!set)
        return NULL;
    @try {
        for (CFIndex i = 0; i < count; i++)
            [set addObject:(id)values[i]];
    } @catch (id e) {
        [set release];
        @throw;
    }
    set->editable = NO;
    return (CFSetRef)set;
}
CFMutableSetRef CFSetCreateMutableCopy(CFAllocatorRef allocator, CFIndex capacity, CFSetRef source) {
    if (!source)
        return NULL;
    const CFSetCallBacks *cb = [(id)source isKindOfClass:MineCFSet.class]
                                   ? &((MineCFSet *)source)->callbacks
                                   : &kCFTypeSetCallBacks;
    MineCFSet *copy = (id)CFSetCreateMutable(allocator, capacity, cb);
    if (!copy)
        return NULL;
    @try {
        for (id value in (id)source)
            [copy addObject:value];
    } @catch (id e) {
        [copy release];
        @throw;
    }
    return (CFMutableSetRef)copy;
}
CFSetRef CFSetCreateCopy(CFAllocatorRef allocator, CFSetRef source) {
    MineCFSet *copy = (id)CFSetCreateMutableCopy(allocator, 0, source);
    if (copy)
        copy->editable = NO;
    return (CFSetRef)copy;
}
CFIndex CFSetGetCount(CFSetRef set) { return [(NSSet *)set count]; }
Boolean CFSetGetValueIfPresent(CFSetRef set, const void *value, const void **stored) {
    if ([(id)set isKindOfClass:MineCFSet.class]) {
        MineCFSetMember *record = [(MineCFSet *)set record:value];
        if (!record)
            return 0;
        if (stored)
            *stored = record->pointer;
        return 1;
    }
    id member = [(NSSet *)set member:(id)value];
    if (!member)
        return 0;
    if (stored)
        *stored = member;
    return 1;
}
const void *CFSetGetValue(CFSetRef set, const void *value) {
    const void *out = NULL;
    CFSetGetValueIfPresent(set, value, &out);
    return out;
}
Boolean CFSetContainsValue(CFSetRef set, const void *value) {
    return CFSetGetValueIfPresent(set, value, NULL);
}
CFIndex CFSetGetCountOfValue(CFSetRef set, const void *value) {
    return CFSetContainsValue(set, value) ? 1 : 0;
}
void CFSetGetValues(CFSetRef set, const void **values) {
    if (values)
        for (id value in (NSSet *)set)
            *values++ = value;
}
void CFSetApplyFunction(CFSetRef set, CFSetApplierFunction f, void *context) {
    if (f)
        for (id value in (NSSet *)set)
            f(value, context);
}
void CFSetAddValue(CFMutableSetRef set, const void *value) { [(NSMutableSet *)set addObject:(id)value]; }
static void replaceValue(CFMutableSetRef set, const void *value, BOOL insert) {
    if ([(id)set isKindOfClass:MineCFSet.class]) {
        [(MineCFSet *)set store:value replace:YES insert:insert];
        return;
    }
    NSMutableSet *obj = (id)set;
    id existing = [obj member:(id)value];
    if (existing == value || (!insert && !existing))
        return;
    id held = [(id)value retain];
    if (existing)
        [obj removeObject:existing];
    [obj addObject:held];
    [held release];
}
void CFSetSetValue(CFMutableSetRef set, const void *value) { replaceValue(set, value, YES); }
void CFSetReplaceValue(CFMutableSetRef set, const void *value) { replaceValue(set, value, NO); }
void CFSetRemoveValue(CFMutableSetRef set, const void *value) {
    [(NSMutableSet *)set removeObject:(id)value];
}
void CFSetRemoveAllValues(CFMutableSetRef set) { [(NSMutableSet *)set removeAllObjects]; }
