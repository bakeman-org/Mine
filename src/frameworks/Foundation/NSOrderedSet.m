/* SPDX-License-Identifier: MIT -- ordered object storage over Mine collections. */
#import "FoundationPrivate.h"
#import <Foundation/NSOrderedSet.h>
#import <Foundation/NSMapTable.h>
#import <Foundation/NSHashTable.h>
#import <Foundation/NSNumber.h>
#import <Foundation/NSString.h>
#include <stdarg.h>

@interface NSOrderedSet () {
  @protected
    NSMutableArray *_orderedItems;
    NSMapTable *_orderedIndexes;
    unsigned long _orderedGeneration;
}
- (instancetype)mineInitWithCapacity:(NSUInteger)capacity;
- (void)mineAppendObject:(id)object;
- (void)mineReindexFrom:(NSUInteger)index;
- (void)mineInstallItems:(NSArray *)items;
@end

/* Public array/set conversions are immutable live proxies. Copies of those
 * proxies are independent snapshots. Owners do not retain their proxies. */
@interface MineOrderedArrayProxy : NSArray {
    NSOrderedSet *_owner;
}
- (instancetype)initWithOwner:(NSOrderedSet *)owner;
@end

@interface MineOrderedSetProxy : NSSet {
    NSOrderedSet *_owner;
}
- (instancetype)initWithOwner:(NSOrderedSet *)owner;
@end

static void orderedObject(id object) {
    if (!object)
        mineRaise(NSInvalidArgumentException, @"An ordered set cannot store nil");
}

@implementation NSOrderedSet
+ (BOOL)supportsSecureCoding { return YES; }
+ (instancetype)orderedSet { return [[[self alloc] init] autorelease]; }
+ (instancetype)orderedSetWithObject:(id)object {
    return [[[self alloc] initWithObject:object] autorelease];
}
+ (instancetype)orderedSetWithObjects:(const id[])objects count:(NSUInteger)count {
    return [[[self alloc] initWithObjects:objects count:count] autorelease];
}
+ (instancetype)orderedSetWithObjects:(id)first, ... {
    NSMutableArray *items = [NSMutableArray array];
    va_list args;
    va_start(args, first);
    @try {
        for (id object = first; object; object = va_arg(args, id))
            [items addObject:object];
    } @finally { va_end(args); }
    return [self orderedSetWithArray:items];
}
+ (instancetype)orderedSetWithArray:(NSArray *)array {
    return [[[self alloc] initWithArray:array] autorelease];
}
+ (instancetype)orderedSetWithArray:(NSArray *)array range:(NSRange)range copyItems:(BOOL)copy {
    return [[[self alloc] initWithArray:array range:range copyItems:copy] autorelease];
}
+ (instancetype)orderedSetWithOrderedSet:(NSOrderedSet *)set {
    return [[[self alloc] initWithOrderedSet:set] autorelease];
}
+ (instancetype)orderedSetWithOrderedSet:(NSOrderedSet *)set range:(NSRange)range copyItems:(BOOL)copy {
    return [[[self alloc] initWithOrderedSet:set range:range copyItems:copy] autorelease];
}
+ (instancetype)orderedSetWithSet:(NSSet *)set {
    return [[[self alloc] initWithSet:set] autorelease];
}
+ (instancetype)orderedSetWithSet:(NSSet *)set copyItems:(BOOL)copy {
    return [[[self alloc] initWithSet:set copyItems:copy] autorelease];
}
- (instancetype)mineInitWithCapacity:(NSUInteger)capacity {
    if ((self = [super init])) {
        @try {
            _orderedItems = [[NSMutableArray alloc] initWithCapacity:capacity];
            _orderedIndexes = [[NSMapTable alloc] initWithKeyOptions:0 valueOptions:0 capacity:capacity];
        } @catch (id error) {
            [self release];
            @throw;
        }
    }
    return self;
}
- (instancetype)init { return [self mineInitWithCapacity:0]; }
- (instancetype)initWithObject:(id)object { return [self initWithObjects:&object count:1]; }
- (instancetype)initWithObjects:(const id[])objects count:(NSUInteger)count {
    if ((self = [self mineInitWithCapacity:count])) {
        @try {
            if (count && !objects)
                mineRaise(NSInvalidArgumentException, @"Missing ordered set objects");
            for (NSUInteger i = 0; i < count; ++i)
                [self mineAppendObject:objects[i]];
        } @catch (id error) { [self release]; @throw; }
    }
    return self;
}
- (instancetype)initWithObjects:(id)first, ... {
    NSMutableArray *items = [NSMutableArray array];
    va_list args;
    va_start(args, first);
    @try {
        for (id object = first; object; object = va_arg(args, id))
            [items addObject:object];
    } @finally { va_end(args); }
    return [self initWithArray:items];
}
- (instancetype)initWithArray:(NSArray *)array {
    return [self initWithArray:array copyItems:NO];
}
- (instancetype)initWithArray:(NSArray *)array copyItems:(BOOL)copy {
    return [self initWithArray:array range:NSMakeRange(0, array.count) copyItems:copy];
}
- (instancetype)initWithArray:(NSArray *)array range:(NSRange)range copyItems:(BOOL)copy {
    @try { mineCheckRange(range, array.count); }
    @catch (id error) { [self release]; @throw; }
    if ((self = [self mineInitWithCapacity:range.length])) {
        @try {
            for (NSUInteger i = 0; i < range.length; ++i) {
                id object = [array objectAtIndex:range.location + i];
                if (copy) {
                    object = [object copyWithZone:NULL];
                    @try { [self mineAppendObject:object]; }
                    @finally { [object release]; }
                } else [self mineAppendObject:object];
            }
        } @catch (id error) { [self release]; @throw; }
    }
    return self;
}
- (instancetype)initWithOrderedSet:(NSOrderedSet *)set {
    return [self initWithOrderedSet:set copyItems:NO];
}
- (instancetype)initWithOrderedSet:(NSOrderedSet *)set copyItems:(BOOL)copy {
    return [self initWithOrderedSet:set range:NSMakeRange(0, set.count) copyItems:copy];
}
- (instancetype)initWithOrderedSet:(NSOrderedSet *)set range:(NSRange)range copyItems:(BOOL)copy {
    return [self initWithArray:set.array range:range copyItems:copy];
}
- (instancetype)initWithSet:(NSSet *)set { return [self initWithSet:set copyItems:NO]; }
- (instancetype)initWithSet:(NSSet *)set copyItems:(BOOL)copy {
    return [self initWithArray:set.allObjects copyItems:copy];
}
- (void)mineAppendObject:(id)object {
    orderedObject(object);
    if ([_orderedIndexes objectForKey:object])
        return;
    [_orderedIndexes setObject:@(_orderedItems.count) forKey:object];
    @try { [_orderedItems addObject:object]; }
    @catch (id error) { [_orderedIndexes removeObjectForKey:object]; @throw; }
    ++_orderedGeneration;
}
- (void)mineReindexFrom:(NSUInteger)index {
    for (NSUInteger i = index; i < _orderedItems.count; ++i)
        [_orderedIndexes setObject:@(i) forKey:[_orderedItems objectAtIndex:i]];
}
- (void)mineInstallItems:(NSArray *)items {
    NSMutableArray *ordered = [[NSMutableArray alloc] initWithCapacity:items.count];
    NSMapTable *indexes = nil;
    @try {
        indexes = [[NSMapTable alloc] initWithKeyOptions:0 valueOptions:0 capacity:items.count];
        for (id object in items) {
            orderedObject(object);
            if (![indexes objectForKey:object]) {
                [indexes setObject:@(ordered.count) forKey:object];
                [ordered addObject:object];
            }
        }
    } @catch (id error) { [ordered release]; [indexes release]; @throw; }
    NSMutableArray *oldItems = _orderedItems;
    NSMapTable *oldIndexes = _orderedIndexes;
    _orderedItems = ordered;
    _orderedIndexes = indexes;
    ++_orderedGeneration;
    [oldIndexes release];
    [oldItems release];
}
- (NSUInteger)count { return _orderedItems.count; }
- (id)firstObject { return _orderedItems.firstObject; }
- (id)lastObject { return _orderedItems.lastObject; }
- (id)objectAtIndex:(NSUInteger)index { return [_orderedItems objectAtIndex:index]; }
- (id)objectAtIndexedSubscript:(NSUInteger)index { return [self objectAtIndex:index]; }
- (NSUInteger)indexOfObject:(id)object {
    NSNumber *index = [_orderedIndexes objectForKey:object];
    return index ? index.unsignedIntegerValue : NSNotFound;
}
- (BOOL)containsObject:(id)object { return [_orderedIndexes objectForKey:object] != nil; }
- (NSArray *)array { return [[[MineOrderedArrayProxy alloc] initWithOwner:self] autorelease]; }
- (NSSet *)set { return [[[MineOrderedSetProxy alloc] initWithOwner:self] autorelease]; }
- (void)getObjects:(id[])objects range:(NSRange)range {
    mineCheckRange(range, self.count);
    if (range.length && !objects)
        mineRaise(NSInvalidArgumentException, @"Missing ordered set destination");
    for (NSUInteger i = 0; i < range.length; ++i)
        objects[i] = [self objectAtIndex:range.location + i];
}
- (NSArray *)objectsAtIndexes:(NSIndexSet *)indexes { return [self.array objectsAtIndexes:indexes]; }
- (NSEnumerator *)objectEnumerator { return [self.array objectEnumerator]; }
- (NSEnumerator *)reverseObjectEnumerator { return [self.array reverseObjectEnumerator]; }
- (NSOrderedSet *)reversedOrderedSet {
    return [NSOrderedSet orderedSetWithArray:self.reverseObjectEnumerator.allObjects];
}
- (BOOL)isEqualToOrderedSet:(NSOrderedSet *)set {
    return self == set || (set && [self.array isEqualToArray:set.array]);
}
- (BOOL)isEqual:(id)object {
    return [object isKindOfClass:[NSOrderedSet class]] && [self isEqualToOrderedSet:object];
}
- (NSUInteger)hash { return self.count; }
- (BOOL)isSubsetOfOrderedSet:(NSOrderedSet *)set {
    if (!set || self.count > set.count) return NO;
    for (id object in self) if (![set containsObject:object]) return NO;
    return YES;
}
- (BOOL)isSubsetOfSet:(NSSet *)set {
    if (!set || self.count > set.count) return NO;
    for (id object in self) if (![set containsObject:object]) return NO;
    return YES;
}
- (BOOL)intersectsOrderedSet:(NSOrderedSet *)set {
    for (id object in self) if ([set containsObject:object]) return YES;
    return NO;
}
- (BOOL)intersectsSet:(NSSet *)set {
    for (id object in self) if ([set containsObject:object]) return YES;
    return NO;
}
- (id)copyWithZone:(NSZone *)zone { return [self retain]; }
- (id)mutableCopyWithZone:(NSZone *)zone { return [[NSMutableOrderedSet alloc] initWithOrderedSet:self]; }
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)state objects:(id[])objects count:(NSUInteger)length {
    if (!state->state) {
        state->mutationsPtr = &_orderedGeneration;
        state->extra[0] = _orderedGeneration;
    } else if (state->extra[0] != _orderedGeneration)
        mineRaise(NSGenericException, @"Ordered set changed during enumeration");
    NSUInteger index = state->state;
    NSUInteger used = self.count > index ? self.count - index : 0;
    if (used > length) used = length;
    for (NSUInteger i = 0; i < used; ++i)
        objects[i] = [self objectAtIndex:index + i];
    state->itemsPtr = objects;
    state->state = index + used;
    return used;
}
- (void)enumerateObjectsUsingBlock:(void (^)(id, NSUInteger, BOOL *))block {
    [self.array enumerateObjectsUsingBlock:block];
}
- (void)enumerateObjectsWithOptions:(NSEnumerationOptions)options usingBlock:(void (^)(id, NSUInteger, BOOL *))block {
    [self.array enumerateObjectsWithOptions:options usingBlock:block];
}
- (void)enumerateObjectsAtIndexes:(NSIndexSet *)indexes options:(NSEnumerationOptions)options usingBlock:(void (^)(id, NSUInteger, BOOL *))block {
    if (!block) mineRaise(NSInvalidArgumentException, @"Missing ordered set handler");
    [self.array enumerateObjectsAtIndexes:indexes options:options usingBlock:block];
}
- (NSUInteger)indexOfObjectPassingTest:(BOOL (^)(id, NSUInteger, BOOL *))block {
    if (!block) mineRaise(NSInvalidArgumentException, @"Missing ordered set predicate");
    return [self.array indexOfObjectPassingTest:block];
}
- (NSUInteger)indexOfObjectWithOptions:(NSEnumerationOptions)options passingTest:(BOOL (^)(id, NSUInteger, BOOL *))block {
    if (!block) mineRaise(NSInvalidArgumentException, @"Missing ordered set predicate");
    return [self.array indexOfObjectWithOptions:options passingTest:block];
}
- (NSIndexSet *)indexesOfObjectsPassingTest:(BOOL (^)(id, NSUInteger, BOOL *))block {
    if (!block) mineRaise(NSInvalidArgumentException, @"Missing ordered set predicate");
    return [self.array indexesOfObjectsPassingTest:block];
}
- (NSIndexSet *)indexesOfObjectsWithOptions:(NSEnumerationOptions)options passingTest:(BOOL (^)(id, NSUInteger, BOOL *))block {
    if (!block) mineRaise(NSInvalidArgumentException, @"Missing ordered set predicate");
    return [self.array indexesOfObjectsWithOptions:options passingTest:block];
}
- (void)encodeWithCoder:(NSCoder *)coder {
    if (!coder.allowsKeyedCoding)
        mineRaise(NSInvalidArgumentException, @"Ordered set requires keyed coding");
    for (NSUInteger i = 0; i < self.count; ++i)
        [coder encodeObject:[self objectAtIndex:i] forKey:[NSString stringWithFormat:@"NS.object.%lu", (unsigned long)i]];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [self init])) {
        @try {
            if (!coder.allowsKeyedCoding)
                mineRaise(NSInvalidUnarchiveOperationException, @"Ordered set requires keyed coding");
            for (NSUInteger i = 0;; ++i) {
                NSString *key = [NSString stringWithFormat:@"NS.object.%lu", (unsigned long)i];
                if (![coder containsValueForKey:key]) break;
                [self mineAppendObject:[coder decodeObjectForKey:key]];
            }
        } @catch (id error) { [self release]; @throw; }
    }
    return self;
}
- (void)dealloc {
    [_orderedIndexes release];
    [_orderedItems release];
    [super dealloc];
}
@end

@implementation NSMutableOrderedSet
+ (instancetype)orderedSetWithCapacity:(NSUInteger)capacity {
    return [[[self alloc] initWithCapacity:capacity] autorelease];
}
- (instancetype)initWithCapacity:(NSUInteger)capacity { return [self mineInitWithCapacity:capacity]; }
- (void)addObject:(id)object { [self mineAppendObject:object]; }
- (void)addObjects:(const id[])objects count:(NSUInteger)count {
    if (count && !objects)
        mineRaise(NSInvalidArgumentException, @"Missing ordered set objects");
    for (NSUInteger i = 0; i < count; ++i) [self addObject:objects[i]];
}
- (void)addObjectsFromArray:(NSArray *)array {
    NSArray *snapshot = [array copy];
    @try { for (id object in snapshot) [self addObject:object]; }
    @finally { [snapshot release]; }
}
- (void)insertObject:(id)object atIndex:(NSUInteger)index {
    orderedObject(object);
    mineCheckRange(NSMakeRange(index, 0), self.count);
    if ([self containsObject:object]) return;
    [_orderedItems insertObject:object atIndex:index];
    [self mineReindexFrom:index];
    ++_orderedGeneration;
}
- (void)insertObjects:(NSArray *)objects atIndexes:(NSIndexSet *)indexes {
    if (objects.count != indexes.count)
        mineRaise(NSInvalidArgumentException, @"Ordered set insertion counts differ");
    if (!objects.count) return;
    NSArray *snapshot = [objects copy];
    NSUInteger *positions = NULL;
    @try {
        positions = mineAlloc(snapshot.count, sizeof(*positions));
        NSMutableArray *added = [NSMutableArray arrayWithCapacity:snapshot.count];
        NSHashTable *pending = [NSHashTable hashTableWithOptions:0];
        NSUInteger virtualCount = self.count, sourceIndex = 0;
        for (NSUInteger index = indexes.firstIndex; index != NSNotFound; index = [indexes indexGreaterThanIndex:index]) {
            mineCheckRange(NSMakeRange(index, 0), virtualCount);
            id object = [snapshot objectAtIndex:sourceIndex++];
            orderedObject(object);
            if ([self containsObject:object] || [pending containsObject:object]) continue;
            if (virtualCount == NSUIntegerMax)
                mineRaise(NSMallocException, @"Ordered set exceeds address space");
            positions[added.count] = index;
            [pending addObject:object];
            [added addObject:object];
            ++virtualCount;
        }
        if (added.count) {
            NSMutableArray *merged = [NSMutableArray arrayWithCapacity:virtualCount];
            NSUInteger oldIndex = 0;
            for (NSUInteger i = 0; i < added.count; ++i) {
                while (merged.count < positions[i])
                    [merged addObject:[self objectAtIndex:oldIndex++]];
                [merged addObject:[added objectAtIndex:i]];
            }
            while (oldIndex < self.count) [merged addObject:[self objectAtIndex:oldIndex++]];
            [self mineInstallItems:merged];
        }
    } @finally { free(positions); [snapshot release]; }
}
- (void)removeObject:(id)object {
    NSUInteger index = [self indexOfObject:object];
    if (index != NSNotFound) [self removeObjectAtIndex:index];
}
- (void)removeObjectAtIndex:(NSUInteger)index {
    id object = [[self objectAtIndex:index] retain];
    [_orderedIndexes removeObjectForKey:object];
    [_orderedItems removeObjectAtIndex:index];
    [self mineReindexFrom:index];
    ++_orderedGeneration;
    [object release];
}
- (void)removeObjectsAtIndexes:(NSIndexSet *)indexes {
    if (!indexes.count) return;
    mineCheckRange(NSMakeRange(indexes.lastIndex, 1), self.count);
    NSMutableArray *kept = [NSMutableArray arrayWithCapacity:self.count - indexes.count];
    NSUInteger remove = indexes.firstIndex;
    for (NSUInteger i = 0; i < self.count; ++i) {
        if (i == remove) remove = [indexes indexGreaterThanIndex:remove];
        else [kept addObject:[self objectAtIndex:i]];
    }
    [self mineInstallItems:kept];
}
- (void)removeObjectsInRange:(NSRange)range {
    mineCheckRange(range, self.count);
    if (range.length)
        [self removeObjectsAtIndexes:[NSIndexSet indexSetWithIndexesInRange:range]];
}
- (void)mineKeepObjectsIn:(id<NSFastEnumeration>)collection matching:(BOOL)matching {
    NSHashTable *members = [NSHashTable hashTableWithOptions:0];
    for (id object in collection) [members addObject:object];
    NSMutableArray *kept = [NSMutableArray arrayWithCapacity:self.count];
    for (id object in self)
        if ([members containsObject:object] == matching) [kept addObject:object];
    if (kept.count != self.count) [self mineInstallItems:kept];
}
- (void)removeObjectsInArray:(NSArray *)objects { [self mineKeepObjectsIn:objects matching:NO]; }
- (void)removeAllObjects {
    if (!self.count) return;
    [self mineInstallItems:[NSArray array]];
}
- (void)replaceObjectAtIndex:(NSUInteger)index withObject:(id)object {
    orderedObject(object);
    mineCheckRange(NSMakeRange(index, 1), self.count);
    if ([self containsObject:object]) return;
    id old = [[self objectAtIndex:index] retain];
    [_orderedItems replaceObjectAtIndex:index withObject:object];
    [_orderedIndexes removeObjectForKey:old];
    [_orderedIndexes setObject:@(index) forKey:object];
    ++_orderedGeneration;
    [old release];
}
- (void)setObject:(id)object atIndex:(NSUInteger)index {
    if (index == self.count) [self addObject:object];
    else [self replaceObjectAtIndex:index withObject:object];
}
- (void)setObject:(id)object atIndexedSubscript:(NSUInteger)index { [self setObject:object atIndex:index]; }
- (void)exchangeObjectAtIndex:(NSUInteger)first withObjectAtIndex:(NSUInteger)second {
    mineCheckRange(NSMakeRange(first, 1), self.count);
    mineCheckRange(NSMakeRange(second, 1), self.count);
    if (first == second) return;
    id a = [[self objectAtIndex:first] retain], b = [[self objectAtIndex:second] retain];
    [_orderedItems replaceObjectAtIndex:first withObject:b];
    [_orderedItems replaceObjectAtIndex:second withObject:a];
    [_orderedIndexes setObject:@(second) forKey:a];
    [_orderedIndexes setObject:@(first) forKey:b];
    ++_orderedGeneration;
    [a release]; [b release];
}
- (void)unionOrderedSet:(NSOrderedSet *)set { [self addObjectsFromArray:set.array]; }
- (void)unionSet:(NSSet *)set { [self addObjectsFromArray:set.allObjects]; }
- (void)minusOrderedSet:(NSOrderedSet *)set { [self mineKeepObjectsIn:set matching:NO]; }
- (void)minusSet:(NSSet *)set { [self mineKeepObjectsIn:set matching:NO]; }
- (void)intersectOrderedSet:(NSOrderedSet *)set { [self mineKeepObjectsIn:set matching:YES]; }
- (void)intersectSet:(NSSet *)set { [self mineKeepObjectsIn:set matching:YES]; }
- (id)copyWithZone:(NSZone *)zone { return [[NSOrderedSet alloc] initWithOrderedSet:self]; }
@end

@implementation MineOrderedArrayProxy
- (instancetype)initWithOwner:(NSOrderedSet *)owner {
    if ((self = [super init])) _owner = [owner retain];
    return self;
}
- (NSUInteger)count { return _owner.count; }
- (id)objectAtIndex:(NSUInteger)index { return [_owner objectAtIndex:index]; }
- (NSUInteger)indexOfObject:(id)object { return [_owner indexOfObject:object]; }
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)state objects:(id[])objects count:(NSUInteger)count {
    return [_owner countByEnumeratingWithState:state objects:objects count:count];
}
- (id)copyWithZone:(NSZone *)zone { return [[NSArray alloc] initWithArray:self]; }
- (void)dealloc { [_owner release]; [super dealloc]; }
@end

@implementation MineOrderedSetProxy
- (instancetype)initWithOwner:(NSOrderedSet *)owner {
    if ((self = [super init])) _owner = [owner retain];
    return self;
}
- (NSUInteger)count { return _owner.count; }
- (id)anyObject { return _owner.firstObject; }
- (NSArray *)allObjects { return [[_owner.array copy] autorelease]; }
- (id)member:(id)object {
    NSUInteger index = [_owner indexOfObject:object];
    return index == NSNotFound ? nil : [_owner objectAtIndex:index];
}
- (BOOL)containsObject:(id)object { return [_owner containsObject:object]; }
- (NSEnumerator *)objectEnumerator { return [_owner objectEnumerator]; }
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)state objects:(id[])objects count:(NSUInteger)count {
    return [_owner countByEnumeratingWithState:state objects:objects count:count];
}
- (void)enumerateObjectsWithOptions:(NSEnumerationOptions)options usingBlock:(void (^)(id, BOOL *))block {
    if (!block) mineRaise(NSInvalidArgumentException, @"Missing set handler");
    [_owner enumerateObjectsWithOptions:options usingBlock:^(id object, NSUInteger index, BOOL *stop) {
        block(object, stop);
    }];
}
- (id)copyWithZone:(NSZone *)zone { return [[NSSet alloc] initWithArray:_owner.array]; }
- (id)mutableCopyWithZone:(NSZone *)zone { return [[NSMutableSet alloc] initWithArray:_owner.array]; }
- (void)dealloc { [_owner release]; [super dealloc]; }
@end
