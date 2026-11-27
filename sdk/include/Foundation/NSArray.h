/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSEnumerator.h>
#import <Foundation/NSIndexSet.h>
#import <Foundation/NSRange.h>
@class NSString;
#if __has_feature(blocks)
typedef NSComparisonResult (^NSComparator)(id, id);
#endif
typedef NS_OPTIONS(NSUInteger, NSBinarySearchingOptions) {
    NSBinarySearchingFirstEqual = 1UL << 8,
    NSBinarySearchingLastEqual = 1UL << 9,
    NSBinarySearchingInsertionIndex = 1UL << 10
};
@interface NSArray<__covariant ObjectType>
    : NSObject <NSCopying, NSMutableCopying, NSFastEnumeration>
+ (instancetype)array;
+ (instancetype)arrayWithObject:(ObjectType)object;
+ (instancetype)arrayWithObjects:(const ObjectType[])objects count:(NSUInteger)count;
+ (instancetype)arrayWithArray:(NSArray<ObjectType> *)array;
- (instancetype)initWithObjects:(const ObjectType[])objects count:(NSUInteger)count;
- (instancetype)initWithArray:(NSArray<ObjectType> *)array;
- (instancetype)initWithArray:(NSArray<ObjectType> *)array copyItems:(BOOL)copyItems;
@property(readonly) NSUInteger count;
@property(readonly) ObjectType firstObject, lastObject;
- (ObjectType)objectAtIndex:(NSUInteger)index;
- (void)getObjects:(ObjectType __unsafe_unretained [])objects range:(NSRange)range;
- (void)getObjects:(ObjectType __unsafe_unretained [])objects;
- (ObjectType)objectAtIndexedSubscript:(NSUInteger)index;
- (NSUInteger)indexOfObject:(ObjectType)object;
- (BOOL)containsObject:(ObjectType)object;
- (NSArray<ObjectType> *)subarrayWithRange:(NSRange)range;
- (BOOL)isEqualToArray:(NSArray<ObjectType> *)other;
@end
@interface NSMutableArray<ObjectType> : NSArray <ObjectType>
+ (instancetype)arrayWithCapacity:(NSUInteger)capacity;
- (instancetype)initWithCapacity:(NSUInteger)capacity;
- (void)addObject:(ObjectType)object;
- (void)insertObject:(ObjectType)object atIndex:(NSUInteger)index;
- (void)insertObjects:(NSArray<ObjectType> *)objects atIndexes:(NSIndexSet *)indexes;
- (void)removeObjectsAtIndexes:(NSIndexSet *)indexes;
- (void)replaceObjectsAtIndexes:(NSIndexSet *)indexes withObjects:(NSArray<ObjectType> *)objects;
- (void)replaceObjectsInRange:(NSRange)range withObjectsFromArray:(NSArray<ObjectType> *)objects;
- (void)replaceObjectsInRange:(NSRange)range withObjectsFromArray:(NSArray<ObjectType> *)objects range:(NSRange)source;
- (void)removeObjectsInRange:(NSRange)range;
- (void)replaceObjectAtIndex:(NSUInteger)index withObject:(ObjectType)object;
- (void)setObject:(ObjectType)object atIndexedSubscript:(NSUInteger)index;
- (void)removeObjectAtIndex:(NSUInteger)index;
- (void)removeLastObject;
- (void)removeAllObjects;
@end
@interface NSArray <ObjectType>(NSArrayTraversal)
+ (instancetype)arrayWithObjects:(ObjectType)first, ...;
- (instancetype)initWithObjects:(ObjectType)firstObject, ...;
- (NSUInteger)indexOfObjectIdenticalTo:(ObjectType)object;
- (NSArray *)arrayByAddingObject:(ObjectType)object;
- (NSArray *)arrayByAddingObjectsFromArray:(NSArray *)objects;
- (void)makeObjectsPerformSelector:(SEL)selector;
- (void)makeObjectsPerformSelector:(SEL)selector withObject:(id)object;
- (NSEnumerator<ObjectType> *)objectEnumerator;
- (NSEnumerator<ObjectType> *)reverseObjectEnumerator;
- (NSArray *)objectsAtIndexes:(NSIndexSet *)indexes;
- (NSString *)componentsJoinedByString:(NSString *)separator;
- (NSArray *)sortedArrayUsingSelector:(SEL)selector;
- (NSArray *)sortedArrayUsingFunction:(NSInteger (*)(id, id, void *))function
                              context:(void *)context;
#if __has_feature(blocks)
- (NSUInteger)indexOfObject:(ObjectType)object
             inSortedRange:(NSRange)range
                   options:(NSBinarySearchingOptions)options
           usingComparator:(NSComparator)comparator;
- (NSArray *)sortedArrayUsingComparator:(NSComparator)comparator;
- (NSArray *)sortedArrayWithOptions:(NSSortOptions)options usingComparator:(NSComparator)comparator;
- (void)enumerateObjectsUsingBlock:(void (^)(ObjectType, NSUInteger, BOOL *))block;
- (void)enumerateObjectsWithOptions:(NSEnumerationOptions)options
                         usingBlock:(void (^)(ObjectType, NSUInteger, BOOL *))block;
- (void)enumerateObjectsAtIndexes:(NSIndexSet *)indexes
                          options:(NSEnumerationOptions)opts
                       usingBlock:(void (^)(ObjectType, NSUInteger, BOOL *))block;
- (NSUInteger)indexOfObjectPassingTest:(BOOL (^)(ObjectType, NSUInteger, BOOL *))block;
- (NSUInteger)indexOfObjectWithOptions:(NSEnumerationOptions)options
                           passingTest:(BOOL (^)(ObjectType, NSUInteger, BOOL *))block;
- (NSIndexSet *)indexesOfObjectsPassingTest:(BOOL (^)(ObjectType, NSUInteger, BOOL *))block;
- (NSIndexSet *)indexesOfObjectsWithOptions:(NSEnumerationOptions)options
                                passingTest:(BOOL (^)(ObjectType, NSUInteger, BOOL *))block;
#endif
@end
@interface NSMutableArray <ObjectType>(NSMutableArrayTraversal)
- (void)addObjectsFromArray:(NSArray *)objects;
- (void)setArray:(NSArray *)array;
- (void)removeObject:(ObjectType)object;
- (void)removeObjectIdenticalTo:(ObjectType)object;
- (void)removeObjectsInArray:(NSArray<ObjectType> *)objects;
- (void)sortUsingSelector:(SEL)selector;
- (void)sortUsingFunction:(NSInteger (*)(id, id, void *))function context:(void *)context;
#if __has_feature(blocks)
- (void)sortUsingComparator:(NSComparator)comparator;
- (void)sortWithOptions:(NSSortOptions)options usingComparator:(NSComparator)comparator;
#endif
@end
@class NSURL, NSError;
@interface NSArray (NSArrayFileContents)
+ (instancetype)arrayWithContentsOfFile:(NSString *)source;
- (instancetype)initWithContentsOfFile:(NSString *)source;
- (BOOL)writeToFile:(NSString *)destination atomically:(BOOL)atomic;
+ (instancetype)arrayWithContentsOfURL:(NSURL *)source;
+ (instancetype)arrayWithContentsOfURL:(NSURL *)source error:(NSError **)error;
- (instancetype)initWithContentsOfURL:(NSURL *)source;
- (instancetype)initWithContentsOfURL:(NSURL *)source error:(NSError **)error;
- (BOOL)writeToURL:(NSURL *)destination atomically:(BOOL)atomic;
@end
