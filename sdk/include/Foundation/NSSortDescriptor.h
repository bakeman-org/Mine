/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSSet.h>
#import <Foundation/NSCoder.h>
@interface NSSortDescriptor : NSObject <NSCopying, NSSecureCoding>
+ (instancetype)sortDescriptorWithKey:(NSString *)key ascending:(BOOL)ascending;
+ (instancetype)sortDescriptorWithKey:(NSString *)key
                            ascending:(BOOL)ascending
                             selector:(SEL)selector;
- (instancetype)initWithKey:(NSString *)key ascending:(BOOL)ascending;
- (instancetype)initWithKey:(NSString *)key ascending:(BOOL)ascending selector:(SEL)selector;
#if __has_feature(blocks)
+ (instancetype)sortDescriptorWithKey:(NSString *)key
                            ascending:(BOOL)ascending
                           comparator:(NSComparator)comparator;
- (instancetype)initWithKey:(NSString *)key
                  ascending:(BOOL)ascending
                 comparator:(NSComparator)comparator;
@property(readonly, copy) NSComparator comparator;
#endif
@property(readonly, copy) NSString *key;
@property(readonly) BOOL ascending;
@property(readonly) SEL selector;
@property(readonly) NSSortDescriptor *reversedSortDescriptor;
- (NSComparisonResult)compareObject:(id)first toObject:(id)second;
@end
@interface NSArray (NSSortDescriptorSorting)
- (NSArray *)sortedArrayUsingDescriptors:(NSArray<NSSortDescriptor *> *)descriptors;
@end
@interface NSMutableArray (NSSortDescriptorSorting)
- (void)sortUsingDescriptors:(NSArray<NSSortDescriptor *> *)descriptors;
@end
@interface NSSet (NSSortDescriptorSorting)
- (NSArray *)sortedArrayUsingDescriptors:(NSArray<NSSortDescriptor *> *)descriptors;
@end
