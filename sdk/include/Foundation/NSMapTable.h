// SPDX-License-Identifier: MIT
#pragma once
#import <Foundation/NSEnumerator.h>

typedef NSUInteger NSMapTableOptions;
enum {
    NSMapTableStrongMemory = 0,
    NSMapTableZeroingWeakMemory = 1,
    NSMapTableWeakMemory = 5,
    NSMapTableObjectPointerPersonality = 2 << 8,
    NSMapTableCopyIn = 1 << 16,
};

@interface NSMapTable<KeyType, ObjectType> : NSObject <NSCopying, NSFastEnumeration>
+ (instancetype)mapTableWithKeyOptions:(NSMapTableOptions)keyOptions valueOptions:(NSMapTableOptions)valueOptions;
+ (instancetype)strongToStrongObjectsMapTable;
+ (instancetype)weakToStrongObjectsMapTable;
+ (instancetype)strongToWeakObjectsMapTable;
+ (instancetype)weakToWeakObjectsMapTable;
- (instancetype)initWithKeyOptions:(NSMapTableOptions)keyOptions
                      valueOptions:(NSMapTableOptions)valueOptions
                          capacity:(NSUInteger)capacity;
@property(readonly) NSUInteger count;
- (ObjectType)objectForKey:(KeyType)key;
- (void)setObject:(ObjectType)object forKey:(KeyType)key;
- (void)removeObjectForKey:(KeyType)key;
- (void)removeAllObjects;
- (NSEnumerator<KeyType> *)keyEnumerator;
- (NSEnumerator<ObjectType> *)objectEnumerator;
@end

@class NSArray, NSString;
#include <stdint.h>
#define NSNotAPointerMapKey ((const void *)0)
#define NSNotAnIntMapKey ((const void *)(uintptr_t)0x80000000UL)
#define NSNotAnIntegerMapKey ((const void *)((uintptr_t)1<<(sizeof(uintptr_t)*8-1)))
typedef struct {
 NSUInteger (*hash)(NSMapTable *,const void *);
 BOOL (*isEqual)(NSMapTable *,const void *,const void *);
 void (*retain)(NSMapTable *,const void *);
 void (*release)(NSMapTable *,void *);
 NSString *(*describe)(NSMapTable *,const void *);
 const void *notAKeyMarker;
} NSMapTableKeyCallBacks;
typedef struct {
 void (*retain)(NSMapTable *,const void *);
 void (*release)(NSMapTable *,void *);
 NSString *(*describe)(NSMapTable *,const void *);
} NSMapTableValueCallBacks;
typedef struct { NSUInteger _pi, _si; void *_bs; } NSMapEnumerator;
FOUNDATION_EXPORT const NSMapTableKeyCallBacks NSIntegerMapKeyCallBacks,NSIntMapKeyCallBacks,NSNonOwnedPointerMapKeyCallBacks,NSNonOwnedPointerOrNullMapKeyCallBacks,NSNonRetainedObjectMapKeyCallBacks,NSObjectMapKeyCallBacks,NSOwnedPointerMapKeyCallBacks;
FOUNDATION_EXPORT const NSMapTableValueCallBacks NSIntegerMapValueCallBacks,NSIntMapValueCallBacks,NSNonOwnedPointerMapValueCallBacks,NSNonRetainedObjectMapValueCallBacks,NSObjectMapValueCallBacks,NSOwnedPointerMapValueCallBacks;
FOUNDATION_EXPORT NSMapTable *NSCreateMapTable(NSMapTableKeyCallBacks,NSMapTableValueCallBacks,NSUInteger);
FOUNDATION_EXPORT NSMapTable *NSCreateMapTableWithZone(NSMapTableKeyCallBacks,NSMapTableValueCallBacks,NSUInteger,NSZone *);
FOUNDATION_EXPORT void NSFreeMapTable(NSMapTable *);
FOUNDATION_EXPORT void NSResetMapTable(NSMapTable *);
FOUNDATION_EXPORT NSUInteger NSCountMapTable(NSMapTable *);
FOUNDATION_EXPORT void *NSMapGet(NSMapTable *,const void *);
FOUNDATION_EXPORT BOOL NSMapMember(NSMapTable *,const void *,void **,void **);
FOUNDATION_EXPORT void NSMapInsert(NSMapTable *,const void *,const void *);
FOUNDATION_EXPORT void NSMapInsertKnownAbsent(NSMapTable *,const void *,const void *);
FOUNDATION_EXPORT void *NSMapInsertIfAbsent(NSMapTable *,const void *,const void *);
FOUNDATION_EXPORT void NSMapRemove(NSMapTable *,const void *);
FOUNDATION_EXPORT NSMapTable *NSCopyMapTableWithZone(NSMapTable *,NSZone *);
FOUNDATION_EXPORT BOOL NSCompareMapTables(NSMapTable *,NSMapTable *);
FOUNDATION_EXPORT NSArray *NSAllMapTableKeys(NSMapTable *);
FOUNDATION_EXPORT NSArray *NSAllMapTableValues(NSMapTable *);
FOUNDATION_EXPORT NSString *NSStringFromMapTable(NSMapTable *);
FOUNDATION_EXPORT NSMapEnumerator NSEnumerateMapTable(NSMapTable *);
FOUNDATION_EXPORT BOOL NSNextMapEnumeratorPair(NSMapEnumerator *, void **key, void **value);
FOUNDATION_EXPORT void NSEndMapTableEnumeration(NSMapEnumerator *);
