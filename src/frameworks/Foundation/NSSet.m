/* SPDX-License-Identifier: MIT */
#import "FoundationPrivate.h"
#import "MineCollectionStorage.h"
#import <Foundation/NSSet.h>
#import <Foundation/NSHashTable.h>
#import <Foundation/NSMapTable.h>
#import <Foundation/NSPointerArray.h>
#include <objc/runtime.h>
#include <stdarg.h>
#include <string.h>
typedef struct {
    NSMutableArray *members;
} MineSetStorage;

@interface NSSet (MineSetStorage)
- (MineSetStorage *)mineSetStorage;
@end
@interface MineStoredSet : NSSet { MineSetStorage _storage; }
@end
@interface MineStoredMutableSet : NSMutableSet { MineSetStorage _storage; }
@end
@interface MineSetStorageOwner : NSObject { @public MineSetStorage storage; }
@end
static void clearSetStorage(MineSetStorage *storage) {
    [storage->members release];
}
@implementation MineSetStorageOwner
- (void)dealloc { clearSetStorage(&storage); [super dealloc]; }
@end
@implementation MineStoredSet
- (MineSetStorage *)mineSetStorage { return &_storage; }
- (void)dealloc { clearSetStorage(&_storage); [super dealloc]; }
@end
@implementation MineStoredMutableSet
- (MineSetStorage *)mineSetStorage { return &_storage; }
- (void)dealloc { clearSetStorage(&_storage); [super dealloc]; }
@end
/* Swift _SetStorage/_SwiftDeferredNSSet and other cluster subclasses keep
 * members in their own layout. Only Mine's concrete classes use ivar storage. */
static BOOL mineSetUsesInlineStorage(id self) {
    Class cls = object_getClass(self);
    return cls == MineStoredSet.class || cls == MineStoredMutableSet.class;
}
static NSArray *setArguments(id first, va_list args) {
    NSMutableArray *items = [NSMutableArray array];
    for (id o = first; o; o = va_arg(args, id))
        [items addObject:o];
    return items;
}
@implementation NSSet
+ (instancetype)allocWithZone:(NSZone *)zone {
    if (self==NSSet.class) return (id)[MineStoredSet allocWithZone:zone];
    if (self==NSMutableSet.class) return (id)[MineStoredMutableSet allocWithZone:zone];
    return [super allocWithZone:zone];
}
- (MineSetStorage *)mineSetStorage {
    MineSetStorageOwner *owner=mineCollectionSubclassStorage(self,MineSetStorageOwner.class);
    return &owner->storage;
}
+ (instancetype)set {
    return [[[self alloc] init] autorelease];
}
+ (instancetype)setWithObject:(id)o {
    return [self setWithObjects:&o count:1];
}
+ (instancetype)setWithObjects:(const id[])items count:(NSUInteger)n {
    return [[[self alloc] initWithObjects:items count:n] autorelease];
}
+ (instancetype)setWithObjects:(id)first, ... {
    va_list args;
    va_start(args, first);
    @try {
        return [self setWithArray:setArguments(first, args)];
    } @finally {
        va_end(args);
    }
}
+ (instancetype)setWithArray:(NSArray *)a {
    return [[[self alloc] initWithArray:a] autorelease];
}
+ (instancetype)setWithSet:(NSSet *)s {
    return [[[self alloc] initWithSet:s] autorelease];
}
- (instancetype)init {
    if ((self = [super init])) {
        MineSetStorage *storage=[self mineSetStorage];
        storage->members = [NSMutableArray new];
    }
    return self;
}
- (instancetype)initWithObjects:(const id[])items count:(NSUInteger)n {
    if ((self = [self init])) {
        MineSetStorage *storage=[self mineSetStorage];
        @try {
            if (n && !items)
                mineRaise(NSInvalidArgumentException, @"Missing set members");
            for (NSUInteger i = 0; i < n; i++)
                if (![storage->members containsObject:items[i]])
                    [storage->members addObject:items[i]];
        } @catch (id e) {
            [self release];
            @throw;
        }
    }
    return self;
}
- (instancetype)initWithObjects:(id)first, ... {
    va_list args;
    va_start(args, first);
    @try {
        return [self initWithArray:setArguments(first, args)];
    } @finally {
        va_end(args);
    }
}
- (instancetype)initWithArray:(NSArray *)a {
    if ((self = [self init])) {
        MineSetStorage *storage=[self mineSetStorage];
        for (id o in a)
            if (![storage->members containsObject:o])
                [storage->members addObject:o];
    }
    return self;
}
- (instancetype)initWithSet:(NSSet *)s {
    return [self initWithArray:s.allObjects];
}
- (NSUInteger)count {
    MineSetStorage *storage=[self mineSetStorage];
    return storage->members.count;
}
- (id)anyObject {
    if (mineSetUsesInlineStorage(self)) {
        MineSetStorage *storage=[self mineSetStorage];
        return storage->members.firstObject;
    }
    return [self.objectEnumerator nextObject];
}
- (void)getObjects:(id[])objects {
    [self getObjects:objects count:self.count];
}
- (void)getObjects:(id[])objects count:(NSUInteger)count {
    if (!objects || !count)
        return;
    NSUInteger filled = 0;
    if (mineSetUsesInlineStorage(self)) {
        MineSetStorage *storage=[self mineSetStorage];
        NSUInteger n = storage->members.count < count ? storage->members.count : count;
        for (; filled < n; filled++)
            objects[filled] = storage->members[filled];
        return;
    }
    id stackbuf[16];
    NSFastEnumerationState state = {0};
    NSUInteger fetched;
    while (filled < count &&
           (fetched = [self countByEnumeratingWithState:&state objects:stackbuf count:16])) {
        for (NSUInteger i = 0; i < fetched && filled < count; i++)
            objects[filled++] = state.itemsPtr[i];
    }
    if (filled)
        return;
    id object;
    NSEnumerator *enumerator = [self objectEnumerator];
    while (filled < count && (object = [enumerator nextObject]))
        objects[filled++] = object;
}
- (NSArray *)allObjects {
    if (mineSetUsesInlineStorage(self)) {
        MineSetStorage *storage=[self mineSetStorage];
        return [[storage->members copy] autorelease];
    }
    /* Foreign/Swift cluster subclasses: never read empty Mine storage.
     * Fast enumeration is the primitive Swift Set overlays implement. */
    NSUInteger expected = self.count;
    NSMutableArray *objects = [NSMutableArray arrayWithCapacity:expected];
    for (id member in self)
        [objects addObject:member];
    if (!expected || objects.count)
        return [[objects copy] autorelease];
    id *buf = expected ? mineAlloc(expected, sizeof(*buf)) : NULL;
    @try {
        if (buf) {
            memset(buf, 0, expected * sizeof(*buf));
            [self getObjects:buf count:expected];
            NSUInteger n = 0;
            while (n < expected && buf[n])
                n++;
            if (n)
                return [NSArray arrayWithObjects:buf count:n];
        }
        id object;
        NSEnumerator *enumerator = [self objectEnumerator];
        while ((object = [enumerator nextObject]))
            [objects addObject:object];
        return [[objects copy] autorelease];
    } @finally {
        free(buf);
    }
}
- (id)member:(id)o {
    MineSetStorage *storage=[self mineSetStorage];
    NSUInteger i = [storage->members indexOfObject:o];
    return i == NSNotFound ? nil : storage->members[i];
}
- (BOOL)containsObject:(id)o {
    return [self member:o] != nil;
}
- (BOOL)isSubsetOfSet:(NSSet *)s {
    if (!s || self.count > s.count)
        return NO;
    for (id o in self)
        if (![s containsObject:o])
            return NO;
    return YES;
}
- (BOOL)intersectsSet:(NSSet *)s {
    for (id o in self)
        if ([s containsObject:o])
            return YES;
    return NO;
}
- (BOOL)isEqualToSet:(NSSet *)s {
    return self == s || (s && self.count == s.count && [self isSubsetOfSet:s]);
}
- (BOOL)isEqual:(id)o {
    return [o isKindOfClass:[NSSet class]] && [self isEqualToSet:o];
}
- (NSUInteger)hash {
    return self.count;
}
- (id)copyWithZone:(NSZone *)zone {
    return [self retain];
}
- (id)mutableCopyWithZone:(NSZone *)zone {
    return [[NSMutableSet alloc] initWithSet:self];
}
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)s
                                  objects:(id[])buf
                                    count:(NSUInteger)n {
    if (mineSetUsesInlineStorage(self)) {
        MineSetStorage *storage=[self mineSetStorage];
        return [storage->members countByEnumeratingWithState:s objects:buf count:n];
    }
    /* Foreign/Swift subclass: never touch empty Mine storage. Walk a subclass
     * objectEnumerator when that primitive is actually overridden. */
    static _Thread_local int busy;
    static unsigned long mutations;
    SEL enumeratorSel = @selector(objectEnumerator);
    if (busy || class_getMethodImplementation(object_getClass(self), enumeratorSel) ==
                    class_getMethodImplementation([NSSet class], enumeratorSel))
        return 0;
    if (!s->state) {
        busy = 1;
        NSEnumerator *enumerator = [self objectEnumerator];
        busy = 0;
        s->extra[0] = (unsigned long)enumerator;
        [enumerator retain];
        s->state = 1;
        s->mutationsPtr = &mutations;
    }
    NSEnumerator *enumerator = (id)s->extra[0];
    s->itemsPtr = buf;
    NSUInteger filled = 0;
    while (filled < n) {
        id object = [enumerator nextObject];
        if (!object) {
            [enumerator release];
            s->extra[0] = 0;
            break;
        }
        buf[filled++] = object;
    }
    return filled;
}
- (NSEnumerator *)objectEnumerator {
    if (mineSetUsesInlineStorage(self)) {
        MineSetStorage *storage=[self mineSetStorage];
        return [storage->members objectEnumerator];
    }
    /* Same shape as NSDictionary -keyEnumerator: derive from fast enumeration
     * when the subclass overrides that primitive (Swift Set does). */
    SEL fastSel = @selector(countByEnumeratingWithState:objects:count:);
    if (class_getMethodImplementation(object_getClass(self), fastSel) !=
        class_getMethodImplementation([NSSet class], fastSel))
        return mineCollectionObjectEnumerator(self);
    return [[NSArray array] objectEnumerator];
}
- (NSSet *)setByAddingObject:(id)o {
    NSMutableSet *r = [[self mutableCopy] autorelease];
    [r addObject:o];
    return [[r copy] autorelease];
}
- (NSSet *)setByAddingObjectsFromSet:(NSSet *)s {
    return [self setByAddingObjectsFromArray:s.allObjects];
}
- (NSSet *)setByAddingObjectsFromArray:(NSArray *)a {
    NSMutableSet *r = [[self mutableCopy] autorelease];
    [r addObjectsFromArray:a];
    return [[r copy] autorelease];
}
- (void)enumerateObjectsUsingBlock:(void (^)(id, BOOL *))block {
    [self enumerateObjectsWithOptions:0 usingBlock:block];
}
- (void)enumerateObjectsWithOptions:(NSUInteger)opts usingBlock:(void (^)(id, BOOL *))block {
    if (mineSetUsesInlineStorage(self)) {
        MineSetStorage *storage=[self mineSetStorage];
        [storage->members enumerateObjectsWithOptions:opts
                                   usingBlock:^(id o, NSUInteger i, BOOL *stop) {
                                     block(o, stop);
                                   }];
        return;
    }
    BOOL stop = NO;
    for (id object in self) {
        block(object, &stop);
        if (stop)
            break;
    }
}
- (NSSet *)objectsPassingTest:(BOOL (^)(id, BOOL *))block {
    return [self objectsWithOptions:0 passingTest:block];
}
- (NSSet *)objectsWithOptions:(NSUInteger)opts passingTest:(BOOL (^)(id, BOOL *))block {
    NSMutableSet *out = [NSMutableSet set];
    [self enumerateObjectsWithOptions:opts
                           usingBlock:^(id o, BOOL *stop) {
                             if (block(o, stop))
                                 [out addObject:o];
                           }];
    return [[out copy] autorelease];
}
@end
@implementation NSMutableSet
+ (instancetype)setWithCapacity:(NSUInteger)n {
    return [[[self alloc] initWithCapacity:n] autorelease];
}
- (instancetype)initWithCapacity:(NSUInteger)n {
    if ((self = [super init])) {
        MineSetStorage *storage=[self mineSetStorage];
        [storage->members release];
        storage->members = [[NSMutableArray alloc] initWithCapacity:n];
    }
    return self;
}
- (void)addObject:(id)o {
    MineSetStorage *storage=[self mineSetStorage];
    if (![storage->members containsObject:o])
        [storage->members addObject:o];
}
- (void)removeObject:(id)o {
    MineSetStorage *storage=[self mineSetStorage];
    NSUInteger i = [storage->members indexOfObject:o];
    if (i != NSNotFound)
        [storage->members removeObjectAtIndex:i];
}
- (void)addObjectsFromArray:(NSArray *)a {
    for (id o in a)
        [self addObject:o];
}
- (void)unionSet:(NSSet *)s {
    if (s != self)
        for (id o in s)
            [self addObject:o];
}
- (void)minusSet:(NSSet *)s {
    if (s == self)
        [self removeAllObjects];
    else
        for (id o in s)
            [self removeObject:o];
}
- (void)intersectSet:(NSSet *)s {
    if (s != self)
        for (id o in self.allObjects)
            if (![s containsObject:o])
                [self removeObject:o];
}
- (void)setSet:(NSSet *)s {
    if (s != self) {
        [self removeAllObjects];
        [self unionSet:s];
    }
}
- (void)removeAllObjects {
    MineSetStorage *storage=[self mineSetStorage];
    [storage->members removeAllObjects];
}
- (id)copyWithZone:(NSZone *)zone {
    return [[NSSet alloc] initWithSet:self];
}
@end

// Object pointer collections share storage and lifetime policy. An entry stays
// at one address until removal, including when the bucket array grows.
extern id objc_initWeakOrNil(id *slot, id object);
extern id objc_storeWeakOrNil(id *slot, id object);
extern id objc_loadWeakRetained(id *slot);
extern void objc_destroyWeak(id *slot);

typedef struct MineObjectEntry {
    struct MineObjectEntry *next;
    NSUInteger hash;
    id key;
    id value;
} MineObjectEntry;

typedef struct {
    MineObjectEntry **buckets;
    NSUInteger capacity, count, mutations;
    NSUInteger keys, values;
    BOOL map;
} MineObjectTable;

enum { MinePointerMemoryMask = 0xff, MinePointerPersonalityMask = 0xff00 };

static BOOL weakMemory(NSUInteger options) {
    NSUInteger memory=options & MinePointerMemoryMask;
    return memory==NSPointerFunctionsWeakMemory || memory==NSPointerFunctionsZeroingWeakMemory;
}
static BOOL opaqueMemory(NSUInteger options) {
    return (options & MinePointerMemoryMask)==NSPointerFunctionsOpaqueMemory;
}
static BOOL identityPersonality(NSUInteger options) {
    return (options & MinePointerPersonalityMask)!=NSPointerFunctionsObjectPersonality;
}
static void checkObjectOptions(NSUInteger options) {
    NSUInteger memory=options & MinePointerMemoryMask, personality=options & MinePointerPersonalityMask;
    const NSUInteger supported=MinePointerMemoryMask | MinePointerPersonalityMask | NSPointerFunctionsCopyIn;
    BOOL object=personality==NSPointerFunctionsObjectPersonality || personality==NSPointerFunctionsObjectPointerPersonality;
    BOOL pointer=personality==NSPointerFunctionsOpaquePersonality || personality==NSPointerFunctionsIntegerPersonality;
    if ((options & ~supported) || (!object && !(pointer && opaqueMemory(options))) ||
        (memory!=NSPointerFunctionsStrongMemory && !weakMemory(options) && !opaqueMemory(options)) ||
        ((options & NSPointerFunctionsCopyIn) && memory!=NSPointerFunctionsStrongMemory))
        mineRaise(NSInvalidArgumentException, @"Unsupported pointer collection options");
}

// A weak read must stay pinned while a client uses it. Opaque pointers are
// borrowed and must never receive an Objective-C memory-management message.
static id retainedSlot(id *slot, NSUInteger options) {
    if (opaqueMemory(options)) return *slot;
    return weakMemory(options) ? objc_loadWeakRetained(slot) : [*slot retain];
}
static void releaseRead(id object, NSUInteger options) {
    if (!opaqueMemory(options)) [object release];
}
static id returnRead(id object, NSUInteger options) {
    return opaqueMemory(options) ? object : [object autorelease];
}
static id initSlot(id *slot, id object, NSUInteger options) {
    if (opaqueMemory(options)) return *slot=object;
    if (weakMemory(options)) return objc_initWeakOrNil(slot,object);
    return *slot=(options & NSPointerFunctionsCopyIn) ? [object copy] : [object retain];
}
static void clearSlot(id *slot, NSUInteger options) {
    if (weakMemory(options)) objc_destroyWeak(slot);
    else releaseRead(*slot,options);
}

static void freeEntry(MineObjectTable *table, MineObjectEntry *entry) {
    clearSlot(&entry->key, table->keys);
    clearSlot(&entry->value, table->values);
    free(entry);
}

static void removeEntry(MineObjectTable *table, MineObjectEntry **link) {
    MineObjectEntry *entry = *link;
    *link = entry->next;
    --table->count;
    ++table->mutations;
    freeEntry(table, entry);
}

static BOOL liveSlot(id *slot, NSUInteger options) {
    id object = retainedSlot(slot, options);
    BOOL present = object != nil;
    releaseRead(object,options);
    return present;
}

/* Weak registrations refer to slot addresses. Only the cell pointers move
 * when the ordered collection grows, inserts, removes or compacts. */
typedef struct { id object; } MinePointerCell;

static MinePointerCell *pointerCell(id object, NSUInteger options) {
    if (!object)
        return NULL;
    MinePointerCell *cell = mineAlloc(1, sizeof(*cell));
    cell->object = nil;
    @try { initSlot(&cell->object, object, options); }
    @catch (id error) { free(cell); @throw; }
    return cell;
}

static void freePointerCell(MinePointerCell *cell, NSUInteger options) {
    if (cell) {
        clearSlot(&cell->object, options);
        free(cell);
    }
}

@interface NSPointerArray () {
    MinePointerCell **_pointerCells;
    NSUInteger _pointerCount, _pointerCapacity, _pointerOptions;
    unsigned long _pointerMutations;
}
- (void)mineReservePointers:(NSUInteger)capacity;
@end

@implementation NSPointerArray
+ (NSPointerArray *)strongObjectsPointerArray {
    return [self pointerArrayWithOptions:NSPointerFunctionsStrongMemory];
}
+ (NSPointerArray *)weakObjectsPointerArray {
    return [self pointerArrayWithOptions:NSPointerFunctionsWeakMemory];
}
+ (id)pointerArrayWithStrongObjects { return [self strongObjectsPointerArray]; }
+ (id)pointerArrayWithWeakObjects { return [self weakObjectsPointerArray]; }
+ (NSPointerArray *)pointerArrayWithOptions:(NSPointerFunctionsOptions)options {
    return [[[self alloc] initWithOptions:options] autorelease];
}
- (instancetype)init { return [self initWithOptions:NSPointerFunctionsStrongMemory]; }
- (instancetype)initWithOptions:(NSPointerFunctionsOptions)options {
    if ((self = [super init])) {
        @try {
            checkObjectOptions(options);
            _pointerOptions = options;
        } @catch (id error) { [self release]; @throw; }
    }
    return self;
}
- (void)mineReservePointers:(NSUInteger)capacity {
    if (capacity <= _pointerCapacity)
        return;
    if (capacity > SIZE_MAX / sizeof(*_pointerCells))
        mineRaise(NSMallocException, @"Pointer array exceeds address space");
    NSUInteger grown = _pointerCapacity > SIZE_MAX / 2 ? capacity : _pointerCapacity * 2;
    if (grown < 8) grown = 8;
    if (grown < capacity || grown > SIZE_MAX / sizeof(*_pointerCells)) grown = capacity;
    MinePointerCell **cells = realloc(_pointerCells, grown * sizeof(*cells));
    if (!cells)
        mineRaise(NSMallocException, @"Pointer array allocation failed");
    _pointerCells = cells;
    _pointerCapacity = grown;
}
- (NSUInteger)count { return _pointerCount; }
- (void)setCount:(NSUInteger)count {
    if (count > _pointerCount) {
        [self mineReservePointers:count];
        memset(_pointerCells + _pointerCount, 0, (count - _pointerCount) * sizeof(*_pointerCells));
        _pointerCount = count;
        ++_pointerMutations;
    } else {
        while (_pointerCount > count)
            [self removePointerAtIndex:_pointerCount - 1];
    }
}
- (void *)pointerAtIndex:(NSUInteger)index {
    if (index >= _pointerCount)
        mineRaise(NSRangeException, @"Pointer index is outside the array");
    MinePointerCell *cell = _pointerCells[index];
    return cell ? returnRead(retainedSlot(&cell->object, _pointerOptions),_pointerOptions) : nil;
}
- (void)addPointer:(void *)pointer { [self insertPointer:pointer atIndex:_pointerCount]; }
- (void)insertPointer:(void *)pointer atIndex:(NSUInteger)index {
    if (index > _pointerCount)
        mineRaise(NSRangeException, @"Pointer insertion index is outside the array");
    [self mineReservePointers:_pointerCount + 1];
    MinePointerCell *cell = pointerCell((id)pointer, _pointerOptions);
    memmove(_pointerCells + index + 1, _pointerCells + index,
            (_pointerCount - index) * sizeof(*_pointerCells));
    _pointerCells[index] = cell;
    ++_pointerCount;
    ++_pointerMutations;
}
- (void)replacePointerAtIndex:(NSUInteger)index withPointer:(void *)pointer {
    if (index >= _pointerCount)
        mineRaise(NSRangeException, @"Pointer replacement index is outside the array");
    MinePointerCell *cell = pointerCell((id)pointer, _pointerOptions);
    MinePointerCell *old = _pointerCells[index];
    _pointerCells[index] = cell;
    ++_pointerMutations;
    freePointerCell(old, _pointerOptions);
}
- (void)removePointerAtIndex:(NSUInteger)index {
    if (index >= _pointerCount)
        mineRaise(NSRangeException, @"Pointer removal index is outside the array");
    MinePointerCell *cell = _pointerCells[index];
    --_pointerCount;
    memmove(_pointerCells + index, _pointerCells + index + 1,
            (_pointerCount - index) * sizeof(*_pointerCells));
    ++_pointerMutations;
    freePointerCell(cell, _pointerOptions);
}
- (void)compact {
    NSUInteger filled = 0;
    for (NSUInteger i = 0; i < _pointerCount; ++i) {
        MinePointerCell *cell = _pointerCells[i];
        if (cell && liveSlot(&cell->object, _pointerOptions))
            _pointerCells[filled++] = cell;
        else
            freePointerCell(cell, _pointerOptions);
    }
    if (filled != _pointerCount) {
        _pointerCount = filled;
        ++_pointerMutations;
    }
}
- (NSArray *)allObjects {
    NSMutableArray *objects = [NSMutableArray arrayWithCapacity:_pointerCount];
    for (NSUInteger i = 0; i < _pointerCount; ++i) {
        id object = [self pointerAtIndex:i];
        if (object) [objects addObject:object];
    }
    return [[objects copy] autorelease];
}
- (id)copyWithZone:(NSZone *)zone {
    NSPointerArray *copy = [[NSPointerArray alloc] initWithOptions:_pointerOptions];
    @try {
        [copy mineReservePointers:_pointerCount];
        for (NSUInteger i = 0; i < _pointerCount; ++i)
            [copy addPointer:[self pointerAtIndex:i]];
    } @catch (id error) { [copy release]; @throw; }
    return copy;
}
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)state
                                 objects:(id [])objects count:(NSUInteger)length {
    state->mutationsPtr = &_pointerMutations;
    state->itemsPtr = objects;
    NSUInteger count = 0;
    while (count < length && state->state < _pointerCount)
        objects[count++] = [self pointerAtIndex:state->state++];
    return count;
}
- (void)dealloc {
    for (NSUInteger i = 0; i < _pointerCount; ++i)
        freePointerCell(_pointerCells[i], _pointerOptions);
    free(_pointerCells);
    [super dealloc];
}
@end

static void reapDeadEntries(MineObjectTable *table) {
    if (!weakMemory(table->keys) && !weakMemory(table->values))
        return;
    for (NSUInteger i = 0; i < table->capacity; ++i) {
        MineObjectEntry **link = &table->buckets[i];
        while (*link) {
            MineObjectEntry *entry = *link;
            if (!liveSlot(&entry->key, table->keys) ||
                (table->map && !liveSlot(&entry->value, table->values)))
                removeEntry(table, link);
            else
                link = &entry->next;
        }
    }
}

static void reserveEntries(MineObjectTable *table, NSUInteger desired) {
    if (desired <= table->capacity - table->capacity / 4)
        return;
    NSUInteger capacity = table->capacity ? table->capacity : 8;
    while (desired > capacity - capacity / 4) {
        if (capacity > SIZE_MAX / 2)
            mineRaise(NSMallocException, @"Pointer collection capacity exceeds address space");
        capacity *= 2;
    }
    MineObjectEntry **buckets = mineAlloc(capacity, sizeof(*buckets));
    memset(buckets, 0, capacity * sizeof(*buckets));
    for (NSUInteger i = 0; i < table->capacity; ++i) {
        MineObjectEntry *entry = table->buckets[i];
        while (entry) {
            MineObjectEntry *next = entry->next;
            NSUInteger bucket = entry->hash & (capacity - 1);
            entry->next = buckets[bucket];
            buckets[bucket] = entry;
            entry = next;
        }
    }
    free(table->buckets);
    table->buckets = buckets;
    table->capacity = capacity;
    ++table->mutations;
}

static NSUInteger keyHash(MineObjectTable *table, id key) {
    if (!identityPersonality(table->keys)) return [key hash];
    uintptr_t bits=(uintptr_t)key;
    return bits ^ (bits >> 4);
}

static MineObjectEntry **findEntry(MineObjectTable *table, id key) {
    if (!key || !table->count)
        return NULL;
    NSUInteger hash = keyHash(table, key);
    for (MineObjectEntry **link = &table->buckets[hash & (table->capacity - 1)]; *link;
         link = &(*link)->next) {
        MineObjectEntry *entry = *link;
        if (entry->hash != hash)
            continue;
        id stored = retainedSlot(&entry->key, table->keys);
        BOOL equal;
        @try {
            equal = stored == key || (!identityPersonality(table->keys) && [stored isEqual:key]);
        } @finally {
            releaseRead(stored,table->keys);
        }
        if (equal)
            return link;
    }
    return NULL;
}

static void insertEntry(MineObjectTable *table, id key, id value) {
    if (table->count >= table->capacity - table->capacity / 4)
        reapDeadEntries(table);
    reserveEntries(table, table->count + 1);
    MineObjectEntry *entry = mineAlloc(1, sizeof(*entry));
    *entry = (MineObjectEntry){0};
    @try {
        id stored = initSlot(&entry->key, key, table->keys);
        if (!stored || (table->map && !initSlot(&entry->value, value, table->values))) {
            freeEntry(table, entry);
            return;
        }
        entry->hash = keyHash(table, stored);
    } @catch (id error) {
        freeEntry(table, entry);
        @throw;
    }
    NSUInteger bucket = entry->hash & (table->capacity - 1);
    entry->next = table->buckets[bucket];
    table->buckets[bucket] = entry;
    ++table->count;
    ++table->mutations;
}

static void clearEntries(MineObjectTable *table) {
    if (!table->count)
        return;
    MineObjectEntry *pending = NULL;
    for (NSUInteger i = 0; i < table->capacity; ++i) {
        for (MineObjectEntry *entry = table->buckets[i]; entry;) {
            MineObjectEntry *next = entry->next;
            entry->next = pending;
            pending = entry;
            entry = next;
        }
        table->buckets[i] = NULL;
    }
    table->count = 0;
    ++table->mutations;
    while (pending) {
        MineObjectEntry *entry = pending;
        pending = pending->next;
        freeEntry(table, entry);
    }
}

static MineObjectEntry *nextEntry(MineObjectTable *table, NSUInteger *bucket, MineObjectEntry *next) {
    while (!next && *bucket < table->capacity)
        next = table->buckets[(*bucket)++];
    return next;
}

static id retainEntryObject(MineObjectTable *table, MineObjectEntry *entry, BOOL value) {
    if (!table->map)
        return retainedSlot(&entry->key, table->keys);
    id key = retainedSlot(&entry->key, table->keys);
    id object = key ? retainedSlot(&entry->value, table->values) : nil;
    if (key && object) {
        if (value) {
            releaseRead(key,table->keys);
            return object;
        }
        releaseRead(object,table->values);
        return key;
    }
    releaseRead(key,table->keys);
    return nil;
}

static NSArray *entryObjects(MineObjectTable *table, BOOL values) {
    reapDeadEntries(table);
    NSMutableArray *objects = [NSMutableArray arrayWithCapacity:table->count];
    NSUInteger bucket = 0;
    for (MineObjectEntry *entry = nextEntry(table, &bucket, NULL); entry;
         entry = nextEntry(table, &bucket, entry->next)) {
        id object = retainEntryObject(table, entry, values);
        if (object) {
            [objects addObject:object];
            releaseRead(object,values ? table->values : table->keys);
        }
    }
    return [[objects copy] autorelease];
}

@interface MineOpaquePointerEnumerator : NSEnumerator {
    NSPointerArray *_pointers;
    NSUInteger _nextPointer;
}
- (instancetype)initWithTable:(MineObjectTable *)table values:(BOOL)values;
@end
@implementation MineOpaquePointerEnumerator
- (instancetype)initWithTable:(MineObjectTable *)table values:(BOOL)values {
    if ((self=[super init])) {
        _pointers=[[NSPointerArray alloc] initWithOptions:NSPointerFunctionsOpaqueMemory | NSPointerFunctionsOpaquePersonality];
        NSUInteger bucket=0;
        for (MineObjectEntry *entry=nextEntry(table,&bucket,NULL); entry; entry=nextEntry(table,&bucket,entry->next)) {
            id pointer=retainEntryObject(table,entry,values);
            if (pointer) [_pointers addPointer:pointer];
        }
    }
    return self;
}
- (id)nextObject { return _nextPointer < _pointers.count ? [_pointers pointerAtIndex:_nextPointer++] : nil; }
- (void)dealloc { [_pointers release]; [super dealloc]; }
@end
static NSEnumerator *enumeratorForEntries(MineObjectTable *table,BOOL values) {
    if (opaqueMemory(values ? table->values : table->keys))
        return [[[MineOpaquePointerEnumerator alloc] initWithTable:table values:values] autorelease];
    return [entryObjects(table,values) objectEnumerator];
}

static NSUInteger enumerateEntries(MineObjectTable *table, NSFastEnumerationState *state, id *buffer, NSUInteger length) {
    if (!state->state) {
        state->state = 1;
        state->mutationsPtr = &table->mutations;
        state->extra[0] = 0;
        state->extra[1] = 0;
        state->extra[2] = table->mutations;
    } else if (state->extra[2] != table->mutations) {
        mineRaise(NSGenericException, @"Pointer collection mutated during enumeration");
    }
    NSUInteger filled = 0, bucket = state->extra[0];
    MineObjectEntry *next = (MineObjectEntry *)(uintptr_t)state->extra[1];
    while (filled < length) {
        MineObjectEntry *entry = nextEntry(table, &bucket, next);
        if (!entry)
            break;
        next = entry->next;
        id object = retainEntryObject(table, entry, NO);
        if (object)
            buffer[filled++] = returnRead(object,table->keys);
    }
    state->itemsPtr = buffer;
    state->extra[0] = bucket;
    state->extra[1] = (uintptr_t)next;
    return filled;
}

@interface NSHashTable () { MineObjectTable _table; }
@end

@implementation NSHashTable
+ (instancetype)weakObjectsHashTable { return [self hashTableWithOptions:NSHashTableWeakMemory]; }
+ (instancetype)hashTableWithOptions:(NSHashTableOptions)options {
    return [[[self alloc] initWithOptions:options capacity:0] autorelease];
}
- (instancetype)init { return [self initWithOptions:NSHashTableStrongMemory capacity:0]; }
- (instancetype)initWithOptions:(NSHashTableOptions)options capacity:(NSUInteger)capacity {
    if ((self = [super init])) {
        @try {
            checkObjectOptions(options);
            _table.keys = options;
            reserveEntries(&_table, capacity);
        } @catch (id error) {
            [self release];
            @throw;
        }
    }
    return self;
}
- (NSUInteger)count {
    reapDeadEntries(&_table);
    return _table.count;
}
- (id)member:(id)object {
    MineObjectEntry **link = findEntry(&_table, object);
    return link ? returnRead(retainedSlot(&(*link)->key, _table.keys),_table.keys) : nil;
}
- (BOOL)containsObject:(id)object { return findEntry(&_table, object) != NULL; }
- (id)anyObject {
    NSUInteger bucket = 0;
    for (MineObjectEntry *entry = nextEntry(&_table, &bucket, NULL); entry;
         entry = nextEntry(&_table, &bucket, entry->next)) {
        id object = retainedSlot(&entry->key, _table.keys);
        if (object)
            return returnRead(object,_table.keys);
    }
    return nil;
}
- (NSArray *)allObjects { return entryObjects(&_table, NO); }
- (NSEnumerator *)objectEnumerator { return enumeratorForEntries(&_table,NO); }
- (NSHashEnumerator)mineEnumerateHash {
    return (NSHashEnumerator){0, 0, self};
}
- (void *)mineNextHashItem:(NSHashEnumerator *)enumerator {
    NSUInteger bucket = enumerator->_pi;
    MineObjectEntry *entry = (MineObjectEntry *)(uintptr_t)enumerator->_si;
    while ((entry = nextEntry(&_table, &bucket, entry))) {
        enumerator->_pi = bucket;
        enumerator->_si = (NSUInteger)(uintptr_t)entry->next;
        id object = retainedSlot(&entry->key, _table.keys);
        if (object) return (void *)returnRead(object,_table.keys);
        entry = entry->next;
    }
    return NULL;
}
- (NSHashTable *)mineCopyHashTableWithZone:(NSZone *)zone {
    NSHashTable *copy = [[[self class] allocWithZone:zone] initWithOptions:_table.keys capacity:self.count];
    @try {
        for (id item in self) [copy addObject:item];
    } @catch (id exception) {
        [copy release];
        @throw;
    }
    return copy;
}
- (void)addObject:(id)object {
    if (object && !findEntry(&_table, object))
        insertEntry(&_table, object, nil);
}
- (void)removeObject:(id)object {
    MineObjectEntry **link = findEntry(&_table, object);
    if (link)
        removeEntry(&_table, link);
}
- (void)removeAllObjects { clearEntries(&_table); }
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)state objects:(id [])objects count:(NSUInteger)count {
    return enumerateEntries(&_table, state, objects, count);
}
- (void)dealloc {
    clearEntries(&_table);
    free(_table.buckets);
    [super dealloc];
}
@end

@interface NSMapTable () { MineObjectTable _table; }
- (id)mineStoredKey:(id)key;
- (NSMapEnumerator)mineEnumerateMap;
- (BOOL)mineNextMapPair:(NSMapEnumerator *)enumerator key:(void **)key value:(void **)value;
@end

@implementation NSMapTable
+ (instancetype)mapTableWithKeyOptions:(NSMapTableOptions)keys valueOptions:(NSMapTableOptions)values {
    return [[[self alloc] initWithKeyOptions:keys valueOptions:values capacity:0] autorelease];
}
+ (instancetype)strongToStrongObjectsMapTable { return [self mapTableWithKeyOptions:0 valueOptions:0]; }
+ (instancetype)weakToStrongObjectsMapTable { return [self mapTableWithKeyOptions:NSMapTableWeakMemory valueOptions:0]; }
+ (instancetype)strongToWeakObjectsMapTable { return [self mapTableWithKeyOptions:0 valueOptions:NSMapTableWeakMemory]; }
+ (instancetype)weakToWeakObjectsMapTable {
    return [self mapTableWithKeyOptions:NSMapTableWeakMemory valueOptions:NSMapTableWeakMemory];
}
- (instancetype)init { return [self initWithKeyOptions:0 valueOptions:0 capacity:0]; }
- (instancetype)initWithKeyOptions:(NSMapTableOptions)keys valueOptions:(NSMapTableOptions)values capacity:(NSUInteger)capacity {
    if ((self = [super init])) {
        @try {
            checkObjectOptions(keys);
            checkObjectOptions(values);
            _table.map = YES;
            _table.keys = keys;
            _table.values = values;
            reserveEntries(&_table, capacity);
        } @catch (id error) {
            [self release];
            @throw;
        }
    }
    return self;
}
- (NSUInteger)count {
    reapDeadEntries(&_table);
    return _table.count;
}
- (id)objectForKey:(id)key {
    MineObjectEntry **link = findEntry(&_table, key);
    if (!link)
        return nil;
    id object = retainedSlot(&(*link)->value, _table.values);
    if (!object)
        removeEntry(&_table, link);
    return returnRead(object,_table.values);
}
- (id)mineStoredKey:(id)key {
    MineObjectEntry **entry = findEntry(&_table, key);
    return entry ? returnRead(retainEntryObject(&_table,*entry,NO),_table.keys) : nil;
}
- (BOOL)mineMapMemberForKey:(const void *)key storedKey:(void **)storedKey value:(void **)value {
    MineObjectEntry **link=findEntry(&_table,(id)key);
    if (!link) return NO;
    id actualKey=retainedSlot(&(*link)->key,_table.keys);
    id actualValue=retainedSlot(&(*link)->value,_table.values);
    if (!actualKey || !actualValue) {
        releaseRead(actualKey,_table.keys);releaseRead(actualValue,_table.values);
        removeEntry(&_table,link);
        return NO;
    }
    if (storedKey) *storedKey=(void *)returnRead(actualKey,_table.keys); else releaseRead(actualKey,_table.keys);
    if (value) *value=(void *)returnRead(actualValue,_table.values); else releaseRead(actualValue,_table.values);
    return YES;
}
- (id)copyWithZone:(NSZone *)zone {
    return NSCopyMapTableWithZone(self,zone);
}
- (NSMapTable *)mineCopyMapTableWithZone:(NSZone *)zone {
    // Entries have already satisfied copy-on-input. A shallow table copy
    // retains those same keys/values, while later insertions still copy.
    NSMapTable *copy=[[[self class] allocWithZone:zone]
        initWithKeyOptions:_table.keys & ~NSMapTableCopyIn
        valueOptions:_table.values & ~NSMapTableCopyIn capacity:self.count];
    @try {
        NSMapEnumerator iterator=[self mineEnumerateMap];void *key,*value;
        while ([self mineNextMapPair:&iterator key:&key value:&value])
            [copy setObject:(id)value forKey:(id)key];
        copy->_table.keys=_table.keys;copy->_table.values=_table.values;
    } @catch (id exception) { [copy release];@throw; }
    return copy;
}
- (NSString *)mineMapDescription {
    NSMutableString *text=[NSMutableString stringWithString:@"{\n"];
    NSMapEnumerator iterator=[self mineEnumerateMap];void *key,*value;
    while ([self mineNextMapPair:&iterator key:&key value:&value]) {
        NSString *keyText=opaqueMemory(_table.keys) ? [NSString stringWithFormat:@"%p",key] : [(id)key description];
        NSString *valueText=opaqueMemory(_table.values) ? [NSString stringWithFormat:@"%p",value] : [(id)value description];
        [text appendFormat:@"    %@ = %@;\n",keyText,valueText];
    }
    [text appendString:@"}"];return text;
}
- (void)setObject:(id)object forKey:(id)key {
    if (!key)
        return;
    MineObjectEntry **link = findEntry(&_table, key);
    if (!link) {
        if (object)
            insertEntry(&_table, key, object);
        return;
    }
    if (!object) {
        removeEntry(&_table, link);
        return;
    }
    id *slot = &(*link)->value;
    if (weakMemory(_table.values)) {
        if (!objc_storeWeakOrNil(slot, object))
            removeEntry(&_table, link);
    } else {
        id old = *slot;
        initSlot(slot, object, _table.values);
        releaseRead(old,_table.values);
    }
}
- (void)removeObjectForKey:(id)key {
    MineObjectEntry **link = findEntry(&_table, key);
    if (link)
        removeEntry(&_table, link);
}
- (void)removeAllObjects { clearEntries(&_table); }
- (NSEnumerator *)keyEnumerator { return enumeratorForEntries(&_table,NO); }
- (NSEnumerator *)objectEnumerator { return enumeratorForEntries(&_table,YES); }
- (NSMapEnumerator)mineEnumerateMap {
    return (NSMapEnumerator){0, 0, self};
}
- (BOOL)mineNextMapPair:(NSMapEnumerator *)enumerator key:(void **)key value:(void **)value {
    NSUInteger bucket = enumerator->_pi;
    MineObjectEntry *entry = (MineObjectEntry *)(uintptr_t)enumerator->_si;
    while ((entry = nextEntry(&_table, &bucket, entry))) {
        enumerator->_pi = bucket;
        enumerator->_si = (NSUInteger)(uintptr_t)entry->next;
        id storedKey = retainedSlot(&entry->key, _table.keys);
        id storedValue = retainedSlot(&entry->value, _table.values);
        if (storedKey && storedValue) {
            if (key) *key = (void *)returnRead(storedKey,_table.keys); else releaseRead(storedKey,_table.keys);
            if (value) *value = (void *)returnRead(storedValue,_table.values); else releaseRead(storedValue,_table.values);
            return YES;
        }
        releaseRead(storedKey,_table.keys);
        releaseRead(storedValue,_table.values);
        entry = entry->next;
    }
    return NO;
}
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)state objects:(id [])objects count:(NSUInteger)count {
    return enumerateEntries(&_table, state, objects, count);
}
- (void)dealloc {
    clearEntries(&_table);
    free(_table.buckets);
    [super dealloc];
}
@end

@implementation NSCountedSet {
    NSMapTable *_counts;
    NSUInteger _mutations;
}
- (instancetype)init { return [self initWithCapacity:0]; }
- (instancetype)initWithCapacity:(NSUInteger)capacity {
    if ((self = [super init]))
        _counts = [[NSMapTable alloc] initWithKeyOptions:0 valueOptions:0 capacity:capacity];
    return self;
}
- (instancetype)initWithObjects:(const id[])items count:(NSUInteger)count {
    if ((self = [self initWithCapacity:count])) {
        @try {
            if (!items && count) mineRaise(NSInvalidArgumentException, @"Missing counted set members");
            for (NSUInteger index = 0; index < count; ++index) [self addObject:items[index]];
        } @catch (id exception) { [self release]; @throw; }
    }
    return self;
}
- (instancetype)initWithArray:(NSArray *)array {
    if ((self = [self initWithCapacity:array.count]))
        for (id item in array) [self addObject:item];
    return self;
}
- (instancetype)initWithSet:(NSSet *)set {
    if ((self = [self initWithCapacity:set.count])) {
        if ([set isKindOfClass:NSCountedSet.class]) {
            NSCountedSet *source = (NSCountedSet *)set;
            for (id item in source) [_counts setObject:@([source countForObject:item]) forKey:item];
        } else {
            for (id item in set) [self addObject:item];
        }
    }
    return self;
}
- (NSUInteger)count { return _counts.count; }
- (NSUInteger)countForObject:(id)object { return [[_counts objectForKey:object] unsignedIntegerValue]; }
- (id)member:(id)object { return [_counts mineStoredKey:object]; }
- (BOOL)containsObject:(id)object { return [self countForObject:object] != 0; }
- (id)anyObject { return [[_counts keyEnumerator] nextObject]; }
- (NSArray *)allObjects { return [[_counts keyEnumerator] allObjects]; }
- (NSEnumerator *)objectEnumerator { return [_counts keyEnumerator]; }
- (void)addObject:(id)object {
    if (!object) mineRaise(NSInvalidArgumentException, @"A counted set cannot contain nil");
    NSUInteger count = [self countForObject:object];
    if (count == NSUIntegerMax) mineRaise(NSRangeException, @"Counted set member count overflow");
    [_counts setObject:@(count+1) forKey:object];
    ++_mutations;
}
- (void)removeObject:(id)object {
    NSUInteger count = [self countForObject:object];
    if (!count) return;
    if (count == 1) [_counts removeObjectForKey:object];
    else [_counts setObject:@(count-1) forKey:object];
    ++_mutations;
}
- (void)removeAllObjects {
    [_counts removeAllObjects];
    ++_mutations;
}
- (void)minusSet:(NSSet *)set {
    NSArray *items = self.allObjects;
    for (id item in items)
        if ([set containsObject:item]) [_counts removeObjectForKey:item];
    ++_mutations;
}
- (void)intersectSet:(NSSet *)set {
    NSArray *items = self.allObjects;
    for (id item in items)
        if (![set containsObject:item]) [_counts removeObjectForKey:item];
    ++_mutations;
}
- (void)setSet:(NSSet *)set {
    if (set == self) return;
    [self removeAllObjects];
    [self unionSet:set];
}
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)state objects:(id [])objects count:(NSUInteger)capacity {
    NSUInteger count = [_counts countByEnumeratingWithState:state objects:objects count:capacity];
    state->mutationsPtr = &_mutations;
    return count;
}
- (id)copyWithZone:(NSZone *)zone { return [[[self class] allocWithZone:zone] initWithSet:self]; }
- (id)mutableCopyWithZone:(NSZone *)zone { return [self copyWithZone:zone]; }
- (void)dealloc {
    [_counts release];
    [super dealloc];
}
@end
