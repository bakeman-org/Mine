// SPDX-License-Identifier: MIT
#pragma once
#import <Foundation/NSEnumerator.h>

typedef NSUInteger NSHashTableOptions;
enum {
    NSHashTableStrongMemory = 0,
    NSHashTableZeroingWeakMemory = 1,
    NSHashTableWeakMemory = 5,
    NSHashTableObjectPointerPersonality = 2 << 8,
    NSHashTableCopyIn = 1 << 16,
};

@interface NSHashTable<ObjectType> : NSObject <NSFastEnumeration>
+ (instancetype)weakObjectsHashTable;
+ (instancetype)hashTableWithOptions:(NSHashTableOptions)options;
- (instancetype)initWithOptions:(NSHashTableOptions)options capacity:(NSUInteger)capacity;
@property(readonly) NSUInteger count;
@property(readonly) ObjectType anyObject;
@property(readonly, copy) NSArray<ObjectType> *allObjects;
- (NSEnumerator<ObjectType> *)objectEnumerator;
- (ObjectType)member:(ObjectType)object;
- (BOOL)containsObject:(ObjectType)object;
- (void)addObject:(ObjectType)object;
- (void)removeObject:(ObjectType)object;
- (void)removeAllObjects;
@end

typedef struct {
    NSUInteger (*hash)(NSHashTable *, const void *);
    BOOL (*isEqual)(NSHashTable *, const void *, const void *);
    void (*retain)(NSHashTable *, const void *);
    void (*release)(NSHashTable *, void *);
    NSString *(*describe)(NSHashTable *, const void *);
} NSHashTableCallBacks;
typedef struct { NSUInteger _pi, _si; void *_bs; } NSHashEnumerator;
FOUNDATION_EXPORT const NSHashTableCallBacks NSIntegerHashCallBacks, NSIntHashCallBacks;
FOUNDATION_EXPORT const NSHashTableCallBacks NSObjectHashCallBacks, NSNonRetainedObjectHashCallBacks;
FOUNDATION_EXPORT const NSHashTableCallBacks NSNonOwnedPointerHashCallBacks, NSOwnedPointerHashCallBacks;
FOUNDATION_EXPORT const NSHashTableCallBacks NSOwnedObjectIdentityHashCallBacks, NSPointerToStructHashCallBacks;
FOUNDATION_EXPORT NSHashTable *NSCreateHashTable(NSHashTableCallBacks, NSUInteger capacity);
FOUNDATION_EXPORT NSHashTable *NSCreateHashTableWithZone(NSHashTableCallBacks, NSUInteger capacity, NSZone *);
FOUNDATION_EXPORT NSHashTable *NSCopyHashTableWithZone(NSHashTable *, NSZone *);
FOUNDATION_EXPORT void NSFreeHashTable(NSHashTable *);
FOUNDATION_EXPORT void NSResetHashTable(NSHashTable *);
FOUNDATION_EXPORT BOOL NSCompareHashTables(NSHashTable *, NSHashTable *);
FOUNDATION_EXPORT NSUInteger NSCountHashTable(NSHashTable *);
FOUNDATION_EXPORT void *NSHashGet(NSHashTable *, const void *);
FOUNDATION_EXPORT void NSHashInsert(NSHashTable *, const void *);
FOUNDATION_EXPORT void NSHashInsertKnownAbsent(NSHashTable *, const void *);
FOUNDATION_EXPORT void *NSHashInsertIfAbsent(NSHashTable *, const void *);
FOUNDATION_EXPORT void NSHashRemove(NSHashTable *, const void *);
FOUNDATION_EXPORT NSHashEnumerator NSEnumerateHashTable(NSHashTable *);
FOUNDATION_EXPORT void *NSNextHashEnumeratorItem(NSHashEnumerator *);
FOUNDATION_EXPORT void NSEndHashTableEnumeration(NSHashEnumerator *);
FOUNDATION_EXPORT NSString *NSStringFromHashTable(NSHashTable *);
FOUNDATION_EXPORT NSArray *NSAllHashTableObjects(NSHashTable *);
