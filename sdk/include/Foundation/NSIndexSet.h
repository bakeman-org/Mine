/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSRange.h>
typedef NSUInteger NSEnumerationOptions;
enum { NSEnumerationConcurrent = 1, NSEnumerationReverse = 2 };
@interface NSIndexSet : NSObject <NSCopying, NSMutableCopying>
+ (instancetype)indexSet;
+ (instancetype)indexSetWithIndex:(NSUInteger)index;
+ (instancetype)indexSetWithIndexesInRange:(NSRange)range;
- (instancetype)initWithIndex:(NSUInteger)index;
- (instancetype)initWithIndexesInRange:(NSRange)range;
- (instancetype)initWithIndexSet:(NSIndexSet *)other;
@property(readonly) NSUInteger count, firstIndex, lastIndex;
- (NSUInteger)indexGreaterThanIndex:(NSUInteger)index;
- (NSUInteger)indexGreaterThanOrEqualToIndex:(NSUInteger)index;
- (NSUInteger)indexLessThanIndex:(NSUInteger)index;
- (NSUInteger)indexLessThanOrEqualToIndex:(NSUInteger)index;
- (BOOL)containsIndex:(NSUInteger)index;
- (BOOL)containsIndexes:(NSIndexSet *)other;
- (BOOL)containsIndexesInRange:(NSRange)range;
- (BOOL)intersectsIndexesInRange:(NSRange)range;
- (NSUInteger)countOfIndexesInRange:(NSRange)range;
- (BOOL)isEqualToIndexSet:(NSIndexSet *)other;
- (NSUInteger)getIndexes:(NSUInteger *)buffer
                maxCount:(NSUInteger)count
            inIndexRange:(NSRangePointer)range;
#if __has_feature(blocks)
- (void)enumerateIndexesUsingBlock:(void (^)(NSUInteger, BOOL *))block;
- (NSIndexSet *)indexesPassingTest:(BOOL (^)(NSUInteger index, BOOL *stop))predicate;
- (NSIndexSet *)indexesWithOptions:(NSEnumerationOptions)options
                       passingTest:(BOOL (^)(NSUInteger index, BOOL *stop))predicate;
- (NSIndexSet *)indexesInRange:(NSRange)range options:(NSEnumerationOptions)options
                   passingTest:(BOOL (^)(NSUInteger index, BOOL *stop))predicate;
- (NSUInteger)indexPassingTest:(BOOL (^)(NSUInteger index, BOOL *stop))predicate;
- (NSUInteger)indexWithOptions:(NSEnumerationOptions)options
                   passingTest:(BOOL (^)(NSUInteger index, BOOL *stop))predicate;
- (NSUInteger)indexInRange:(NSRange)range options:(NSEnumerationOptions)options
               passingTest:(BOOL (^)(NSUInteger index, BOOL *stop))predicate;
- (void)enumerateIndexesWithOptions:(NSEnumerationOptions)opts
                         usingBlock:(void (^)(NSUInteger, BOOL *))block;
- (void)enumerateRangesUsingBlock:(void (^)(NSRange, BOOL *))block;
- (void)enumerateRangesWithOptions:(NSEnumerationOptions)opts
                        usingBlock:(void (^)(NSRange, BOOL *))block;
#endif
@end
@interface NSMutableIndexSet : NSIndexSet
- (void)addIndex:(NSUInteger)index;
- (void)addIndexes:(NSIndexSet *)other;
- (void)addIndexesInRange:(NSRange)range;
- (void)removeIndex:(NSUInteger)index;
- (void)removeIndexes:(NSIndexSet *)other;
- (void)removeIndexesInRange:(NSRange)range;
- (void)removeAllIndexes;
- (void)shiftIndexesStartingAtIndex:(NSUInteger)index by:(NSInteger)delta;
@end
