/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSObjectController.h>
@interface NSArrayController : NSObjectController
@property(copy) NSArray *contentArray;
@property(readonly,copy) NSArray *arrangedObjects;
@property(readonly,copy) NSIndexSet *selectionIndexes;
@property(readonly) NSUInteger selectionIndex;
@property BOOL preservesSelection, avoidsEmptySelection, selectsInsertedObjects;
- (BOOL)setSelectionIndexes:(NSIndexSet *)indexes;
- (BOOL)setSelectionIndex:(NSUInteger)index;
- (BOOL)addSelectionIndexes:(NSIndexSet *)indexes;
- (BOOL)removeSelectionIndexes:(NSIndexSet *)indexes;
- (BOOL)setSelectedObjects:(NSArray *)objects;
- (void)addObjects:(NSArray *)objects;
- (void)removeObjects:(NSArray *)objects;
- (void)insertObject:(id)object atArrangedObjectIndex:(NSUInteger)index;
- (void)removeObjectAtArrangedObjectIndex:(NSUInteger)index;
- (void)removeObjectsAtArrangedObjectIndexes:(NSIndexSet *)indexes;
- (void)rearrangeObjects;
@end
