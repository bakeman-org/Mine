/* SPDX-License-Identifier: MIT */
#import "CFPrivate.h"
#import <CoreFoundation/CFBag.h>
#import <Foundation/NSException.h>
#include <limits.h>
#include <stdlib.h>

static const void *typeRetain(CFAllocatorRef allocator,const void *value) { return CFRetain(value); }
static const void *stringCopy(CFAllocatorRef allocator,const void *value) { return [(id)value copy]; }
static void typeRelease(CFAllocatorRef allocator,const void *value) { CFRelease(value); }
const CFBagCallBacks kCFTypeBagCallBacks = {0,typeRetain,typeRelease,CFCopyDescription,CFEqual,CFHash};
const CFBagCallBacks kCFCopyStringBagCallBacks = {0,stringCopy,typeRelease,CFCopyDescription,CFEqual,CFHash};

typedef struct BagEntry {
    struct BagEntry *next;
    const void *value;
    CFHashCode hash;
    CFIndex count;
} BagEntry;

@interface MineCFBag : NSObject {
  @public
    CFBagCallBacks callbacks;
    CFAllocatorRef allocator;
    BagEntry **buckets;
    size_t capacity, unique, generation;
    CFIndex count;
    BOOL editable;
}
@end

static void bagError(NSExceptionName name,NSString *reason) {
    @throw [NSException exceptionWithName:name reason:reason userInfo:nil];
}

static CFHashCode bagHash(MineCFBag *bag,const void *value) {
    if (bag->callbacks.hash) return bag->callbacks.hash(value);
    return bag->callbacks.equal ? 0 : ((uintptr_t)value >> 3) ^ ((uintptr_t)value >> 19);
}

static BagEntry **bagSlot(MineCFBag *bag,const void *value,CFHashCode hash) {
    BagEntry **link = bag->buckets+(hash & (bag->capacity-1));
    while (*link) {
        BagEntry *entry = *link;
        if (entry->hash == hash && (entry->value == value || (bag->callbacks.equal && bag->callbacks.equal(entry->value,value)))) break;
        link = &entry->next;
    }
    return link;
}

static BOOL bagReserve(MineCFBag *bag,size_t size) {
    if (size > SIZE_MAX/sizeof(BagEntry *)) return NO;
    BagEntry **buckets = calloc(size,sizeof(*buckets));
    if (!buckets) return NO;
    for (size_t index=0; index<bag->capacity; ++index) {
        BagEntry *entry = bag->buckets[index];
        while (entry) {
            BagEntry *next = entry->next;
            size_t slot = entry->hash & (size-1);
            entry->next = buckets[slot]; buckets[slot] = entry;
            entry = next;
        }
    }
    free(bag->buckets); bag->buckets = buckets; bag->capacity = size;
    return YES;
}

static void bagDestroyEntries(MineCFBag *bag) {
    for (size_t index=0; index<bag->capacity; ++index) {
        BagEntry *entry = bag->buckets[index];
        bag->buckets[index] = NULL;
        while (entry) {
            BagEntry *next = entry->next;
            if (bag->callbacks.release) bag->callbacks.release(bag->allocator,entry->value);
            free(entry); entry = next;
        }
    }
    bag->count = bag->unique = 0; ++bag->generation;
}

static void requireMutable(MineCFBag *bag) {
    if (!bag || !bag->editable) bagError(NSInvalidArgumentException,@"Cannot modify an immutable CFBag");
}

typedef enum { BagAdd, BagReplace, BagSet } BagUpdate;
static void bagStore(MineCFBag *bag,const void *value,CFIndex multiplicity,BagUpdate update) {
    requireMutable(bag);
    CFHashCode hash = bagHash(bag,value);
    BagEntry **slot = bagSlot(bag,value,hash), *entry = *slot;
    if (entry) {
        if (update == BagAdd) {
            if (multiplicity > LONG_MAX-bag->count) bagError(NSRangeException,@"CFBag count overflow");
            entry->count += multiplicity; bag->count += multiplicity;
        } else if (entry->value != value) {
            const void *old = entry->value;
            entry->value = bag->callbacks.retain ? bag->callbacks.retain(bag->allocator,value) : value;
            if (bag->callbacks.release) bag->callbacks.release(bag->allocator,old);
        }
        ++bag->generation;
        return;
    }
    if (update == BagReplace) return;
    if (multiplicity > LONG_MAX-bag->count) bagError(NSRangeException,@"CFBag count overflow");
    if (bag->unique >= bag->capacity-bag->capacity/4) {
        if (bag->capacity > SIZE_MAX/2 || !bagReserve(bag,bag->capacity*2)) bagError(NSMallocException,@"Could not expand CFBag storage");
        slot = bagSlot(bag,value,hash);
    }
    entry = malloc(sizeof(*entry));
    if (!entry) bagError(NSMallocException,@"Could not allocate a CFBag entry");
    @try {
        entry->value = bag->callbacks.retain ? bag->callbacks.retain(bag->allocator,value) : value;
    } @catch (id exception) { free(entry); @throw; }
    entry->hash = hash; entry->count = multiplicity; entry->next = NULL;
    *slot = entry; ++bag->unique; bag->count += multiplicity; ++bag->generation;
}

@implementation MineCFBag
- (NSUInteger)hash { return (NSUInteger)count; }
- (BOOL)isEqual:(id)object {
    if (self == object) return YES;
    if (![object isKindOfClass:MineCFBag.class]) return NO;
    MineCFBag *other = object;
    if (count != other->count || unique != other->unique || callbacks.equal != other->callbacks.equal) return NO;
    for (size_t slot=0; slot<capacity; ++slot)
        for (BagEntry *entry = buckets[slot]; entry; entry = entry->next)
            if (entry->count != CFBagGetCountOfValue((CFBagRef)other,entry->value)) return NO;
    return YES;
}
- (void)dealloc { bagDestroyEntries(self); free(buckets); [super dealloc]; }
@end

CFTypeID CFBagGetTypeID(void) { return (CFTypeID)MineCFBag.class; }
__attribute__((visibility("hidden"))) CFAllocatorRef mineCFBagGetAllocator(CFBagRef bag) {
    return ((MineCFBag *)bag)->allocator;
}
CFMutableBagRef CFBagCreateMutable(CFAllocatorRef allocator,CFIndex capacity,const CFBagCallBacks *callbacks) {
    if (!mineCFSystemAllocator(allocator) || capacity < 0 || (callbacks && callbacks->version)) return NULL;
    size_t size = 16;
    while ((size_t)capacity > size-size/4) { if (size > SIZE_MAX/2) return NULL; size *= 2; }
    MineCFBag *bag = [MineCFBag new];
    if (!bagReserve(bag,size)) { [bag release]; return NULL; }
    if (callbacks) bag->callbacks = *callbacks;
    bag->allocator = allocator ?: CFAllocatorGetDefault();
    bag->editable = YES;
    return (CFMutableBagRef)bag;
}
CFBagRef CFBagCreate(CFAllocatorRef allocator,const void **values,CFIndex count,const CFBagCallBacks *callbacks) {
    if (count < 0 || (count && !values)) return NULL;
    MineCFBag *bag = (MineCFBag *)CFBagCreateMutable(allocator,0,callbacks);
    if (!bag) return NULL;
    @try { for (CFIndex index=0; index<count; ++index) CFBagAddValue((CFMutableBagRef)bag,values[index]); }
    @catch (id exception) { [bag release]; @throw; }
    bag->editable = NO;
    return (CFBagRef)bag;
}
CFMutableBagRef CFBagCreateMutableCopy(CFAllocatorRef allocator,CFIndex capacity,CFBagRef source) {
    MineCFBag *bag = (MineCFBag *)source;
    if (!bag) return NULL;
    CFIndex desired = capacity > (CFIndex)bag->unique ? capacity : (CFIndex)bag->unique;
    MineCFBag *copy = (MineCFBag *)CFBagCreateMutable(allocator,desired,&bag->callbacks);
    if (!copy) return NULL;
    @try {
        for (size_t slot=0; slot<bag->capacity; ++slot)
            for (BagEntry *entry = bag->buckets[slot]; entry; entry = entry->next)
                bagStore(copy,entry->value,entry->count,BagAdd);
    } @catch (id exception) { [copy release]; @throw; }
    return (CFMutableBagRef)copy;
}
CFBagRef CFBagCreateCopy(CFAllocatorRef allocator,CFBagRef source) {
    MineCFBag *copy = (MineCFBag *)CFBagCreateMutableCopy(allocator,0,source);
    if (copy) copy->editable = NO;
    return (CFBagRef)copy;
}
CFIndex CFBagGetCount(CFBagRef source) { return source ? ((MineCFBag *)source)->count : 0; }
CFIndex CFBagGetCountOfValue(CFBagRef source,const void *value) {
    MineCFBag *bag = (MineCFBag *)source;
    BagEntry *entry = bag ? *bagSlot(bag,value,bagHash(bag,value)) : NULL;
    return entry ? entry->count : 0;
}
Boolean CFBagContainsValue(CFBagRef source,const void *value) { return CFBagGetCountOfValue(source,value)>0; }
Boolean CFBagGetValueIfPresent(CFBagRef source,const void *value,const void **output) {
    MineCFBag *bag = (MineCFBag *)source;
    BagEntry *entry = bag ? *bagSlot(bag,value,bagHash(bag,value)) : NULL;
    if (entry && output) *output = entry->value;
    return entry != NULL;
}
const void *CFBagGetValue(CFBagRef source,const void *value) {
    const void *result = NULL;
    CFBagGetValueIfPresent(source,value,&result);
    return result;
}
void CFBagGetValues(CFBagRef source,const void **output) {
    MineCFBag *bag = (MineCFBag *)source;
    if (!bag || !output) return;
    for (size_t slot=0; slot<bag->capacity; ++slot)
        for (BagEntry *entry = bag->buckets[slot]; entry; entry = entry->next)
            for (CFIndex index=0; index<entry->count; ++index) *output++ = entry->value;
}
void CFBagApplyFunction(CFBagRef source,CFBagApplierFunction function,void *context) {
    MineCFBag *bag = (MineCFBag *)source;
    if (!bag || !function) return;
    size_t generation = bag->generation;
    for (size_t slot=0; slot<bag->capacity; ++slot)
        for (BagEntry *entry = bag->buckets[slot]; entry; entry = entry->next)
            for (CFIndex index=0; index<entry->count; ++index) {
                function(entry->value,context);
                if (generation != bag->generation) bagError(NSGenericException,@"CFBag mutated during iteration");
            }
}
void CFBagAddValue(CFMutableBagRef bag,const void *value) { bagStore((MineCFBag *)bag,value,1,BagAdd); }
void CFBagReplaceValue(CFMutableBagRef bag,const void *value) { bagStore((MineCFBag *)bag,value,1,BagReplace); }
void CFBagSetValue(CFMutableBagRef bag,const void *value) { bagStore((MineCFBag *)bag,value,1,BagSet); }
void CFBagRemoveValue(CFMutableBagRef source,const void *value) {
    MineCFBag *bag = (MineCFBag *)source;
    requireMutable(bag);
    BagEntry **link = bagSlot(bag,value,bagHash(bag,value)), *entry = *link;
    if (!entry) return;
    --bag->count; ++bag->generation;
    if (--entry->count) return;
    *link = entry->next; --bag->unique;
    if (bag->callbacks.release) bag->callbacks.release(bag->allocator,entry->value);
    free(entry);
}
void CFBagRemoveAllValues(CFMutableBagRef source) {
    MineCFBag *bag = (MineCFBag *)source;
    requireMutable(bag);
    bagDestroyEntries(bag);
}
