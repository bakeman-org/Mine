/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSArray.h>
#import <Foundation/NSIndexSet.h>
@interface NSSet<__covariant ObjectType> : NSObject <NSCopying, NSMutableCopying, NSFastEnumeration>
+ (instancetype)set;
+ (instancetype)setWithObject:(ObjectType)object;
+ (instancetype)setWithObjects:(const ObjectType[])objects count:(NSUInteger)n;
+ (instancetype)setWithObjects:(ObjectType)first, ...;
+ (instancetype)setWithArray:(NSArray *)array;
+ (instancetype)setWithSet:(NSSet *)set;
- (instancetype)initWithObjects:(const ObjectType[])objects count:(NSUInteger)n;
- (instancetype)initWithObjects:(ObjectType)first, ...;
- (instancetype)initWithArray:(NSArray *)array;
- (instancetype)initWithSet:(NSSet *)set;
@property(readonly) NSUInteger count;
@property(readonly) ObjectType anyObject;
@property(readonly, copy) NSArray<ObjectType> *allObjects;
- (ObjectType)member:(ObjectType)object;
- (BOOL)containsObject:(ObjectType)object;
- (BOOL)isEqualToSet:(NSSet *)other;
- (BOOL)isSubsetOfSet:(NSSet *)other;
- (BOOL)intersectsSet:(NSSet *)other;
- (NSEnumerator<ObjectType> *)objectEnumerator;
- (void)getObjects:(ObjectType __unsafe_unretained[])objects;
- (void)getObjects:(ObjectType __unsafe_unretained[])objects count:(NSUInteger)count;
- (NSSet *)setByAddingObject:(ObjectType)object;
- (NSSet *)setByAddingObjectsFromSet:(NSSet *)other;
- (NSSet *)setByAddingObjectsFromArray:(NSArray *)array;
#if __has_feature(blocks)
- (void)enumerateObjectsUsingBlock:(void (^)(ObjectType, BOOL *))block;
- (void)enumerateObjectsWithOptions:(NSEnumerationOptions)options
                         usingBlock:(void (^)(ObjectType, BOOL *))block;
- (NSSet *)objectsPassingTest:(BOOL (^)(ObjectType, BOOL *))block;
- (NSSet *)objectsWithOptions:(NSEnumerationOptions)options
                  passingTest:(BOOL (^)(ObjectType, BOOL *))block;
#endif
@end
@interface NSMutableSet<ObjectType> : NSSet <ObjectType>
+ (instancetype)setWithCapacity:(NSUInteger)capacity;
- (instancetype)initWithCapacity:(NSUInteger)capacity;
- (void)addObject:(ObjectType)object;
- (void)removeObject:(ObjectType)object;
- (void)addObjectsFromArray:(NSArray *)array;
- (void)unionSet:(NSSet *)other;
- (void)minusSet:(NSSet *)other;
- (void)intersectSet:(NSSet *)other;
- (void)setSet:(NSSet *)other;
- (void)removeAllObjects;
@end
@interface NSCountedSet<ObjectType> : NSMutableSet<ObjectType>
- (NSUInteger)countForObject:(ObjectType)object;
@end
