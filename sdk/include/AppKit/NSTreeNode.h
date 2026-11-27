/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>

@interface NSTreeNode : NSObject
+ (instancetype)treeNodeWithRepresentedObject:(id)object;
- (instancetype)initWithRepresentedObject:(id)object;
@property(readonly, retain) id representedObject;
@property(readonly, getter=isLeaf) BOOL leaf;
@property(readonly, assign) NSTreeNode *parentNode;
@property(readonly, copy) NSArray<NSTreeNode *> *childNodes;
@property(readonly, retain) NSMutableArray<NSTreeNode *> *mutableChildNodes;
@property(readonly, retain) NSIndexPath *indexPath;
- (NSTreeNode *)descendantNodeAtIndexPath:(NSIndexPath *)indexPath;
- (void)sortWithSortDescriptors:(NSArray<NSSortDescriptor *> *)sortDescriptors recursively:(BOOL)recursive;
@end
