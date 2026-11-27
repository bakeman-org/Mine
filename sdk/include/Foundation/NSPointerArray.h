/* SPDX-License-Identifier: MIT -- ordered strong/zeroing-weak object pointers. */
#pragma once
#import <Foundation/NSEnumerator.h>
#import <Foundation/NSPointerFunctions.h>

@interface NSPointerArray : NSObject <NSCopying, NSFastEnumeration>
+ (NSPointerArray *)strongObjectsPointerArray;
+ (NSPointerArray *)weakObjectsPointerArray;
+ (id)pointerArrayWithStrongObjects;
+ (id)pointerArrayWithWeakObjects;
+ (NSPointerArray *)pointerArrayWithOptions:(NSPointerFunctionsOptions)options;
- (instancetype)initWithOptions:(NSPointerFunctionsOptions)options;
@property NSUInteger count;
@property(readonly, copy) NSArray *allObjects;
- (void *)pointerAtIndex:(NSUInteger)index;
- (void)addPointer:(void *)pointer;
- (void)insertPointer:(void *)pointer atIndex:(NSUInteger)index;
- (void)replacePointerAtIndex:(NSUInteger)index withPointer:(void *)pointer;
- (void)removePointerAtIndex:(NSUInteger)index;
- (void)compact;
@end
