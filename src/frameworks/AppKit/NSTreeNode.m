/* SPDX-License-Identifier: MIT */
#import "../Foundation/FoundationPrivate.h"
#import <AppKit/NSTreeNode.h>

@interface NSTreeNode ()
- (void)mineSetParent:(NSTreeNode *)parent;
@end
@interface MineTreeChildren : NSMutableArray
- (instancetype)initWithNode:(NSTreeNode *)node;
@property(nonatomic,readonly) NSArray *snapshot;
- (void)reorder:(NSArray *)children;
@end
@implementation MineTreeChildren {
    __weak NSTreeNode *_node;
    NSMutableArray *_children;
}
- (instancetype)initWithNode:(NSTreeNode *)node {
    if ((self = [super init])) { _node = node; _children = [NSMutableArray new]; }
    return self;
}
- (NSUInteger)count { return _children.count; }
- (id)objectAtIndex:(NSUInteger)index { return [_children objectAtIndex:index]; }
- (id)objectAtIndexedSubscript:(NSUInteger)index { return [_children objectAtIndex:index]; }
- (NSUInteger)indexOfObjectIdenticalTo:(id)object { return [_children indexOfObjectIdenticalTo:object]; }
- (NSArray *)snapshot { return [[_children copy] autorelease]; }
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)state objects:(id *)objects count:(NSUInteger)count {
    return [_children countByEnumeratingWithState:state objects:objects count:count];
}
- (void)insertObject:(id)object atIndex:(NSUInteger)index {
    if (index > _children.count) mineRaise(NSRangeException,@"Tree child insertion is out of bounds");
    if (![object isKindOfClass:NSTreeNode.class]) mineRaise(NSInvalidArgumentException,@"Tree children must be NSTreeNode instances");
    NSTreeNode *node = object;
    for (NSTreeNode *ancestor = _node; ancestor; ancestor = ancestor.parentNode)
        if (ancestor == node) mineRaise(NSInvalidArgumentException,@"A tree node cannot contain itself");
    [node retain];
    @try {
        NSTreeNode *prior = node.parentNode;
        if (prior == _node && prior) {
            NSUInteger previous = [_children indexOfObjectIdenticalTo:node];
            if (previous != NSNotFound && previous<index) --index;
        }
        [prior.mutableChildNodes removeObjectIdenticalTo:node];
        [_node willChangeValueForKey:@"childNodes"];
        [_node willChangeValueForKey:@"leaf"];
        @try { [_children insertObject:node atIndex:index]; [node mineSetParent:_node]; }
        @finally { [_node didChangeValueForKey:@"leaf"]; [_node didChangeValueForKey:@"childNodes"]; }
    } @finally { [node release]; }
}
- (void)addObject:(id)node { [self insertObject:node atIndex:_children.count]; }
- (void)removeObjectAtIndex:(NSUInteger)index {
    NSTreeNode *node = [[_children objectAtIndex:index] retain];
    [_node willChangeValueForKey:@"childNodes"];
    [_node willChangeValueForKey:@"leaf"];
    @try { [_children removeObjectAtIndex:index]; [node mineSetParent:nil]; }
    @finally {
        [_node didChangeValueForKey:@"leaf"]; [_node didChangeValueForKey:@"childNodes"]; [node release];
    }
}
- (void)removeLastObject { if (_children.count) [self removeObjectAtIndex:_children.count-1]; }
- (void)removeObjectIdenticalTo:(id)node {
    NSUInteger index = [_children indexOfObjectIdenticalTo:node];
    if (index != NSNotFound) [self removeObjectAtIndex:index];
}
- (void)replaceObjectAtIndex:(NSUInteger)index withObject:(id)object {
    NSTreeNode *old = [_children objectAtIndex:index];
    if (old == object) return;
    if (![object isKindOfClass:NSTreeNode.class]) mineRaise(NSInvalidArgumentException,@"Tree children must be NSTreeNode instances");
    NSTreeNode *node = object;
    for (NSTreeNode *ancestor = _node; ancestor; ancestor = ancestor.parentNode)
        if (ancestor == node) mineRaise(NSInvalidArgumentException,@"A tree node cannot contain itself");
    [node retain];
    @try {
        [self removeObjectAtIndex:index];
        [self insertObject:node atIndex:index];
    } @finally { [node release]; }
}
- (void)reorder:(NSArray *)children {
    if ([_children isEqual:children]) return;
    [_node willChangeValueForKey:@"childNodes"];
    @try { [_children setArray:children]; }
    @finally { [_node didChangeValueForKey:@"childNodes"]; }
}
- (void)dealloc { [_children release]; [super dealloc]; }
@end

@implementation NSTreeNode {
    id _representedObject;
    __weak NSTreeNode *_parent;
    MineTreeChildren *_children;
}
+ (instancetype)treeNodeWithRepresentedObject:(id)object { return [[[self alloc] initWithRepresentedObject:object] autorelease]; }
- (instancetype)init { return [self initWithRepresentedObject:nil]; }
- (instancetype)initWithRepresentedObject:(id)object {
    if ((self = [super init])) { _representedObject = [object retain]; _children = [[MineTreeChildren alloc] initWithNode:self]; }
    return self;
}
- (id)representedObject { return _representedObject; }
- (NSTreeNode *)parentNode { return _parent; }
- (void)mineSetParent:(NSTreeNode *)parent {
    if (_parent == parent) return;
    [self willChangeValueForKey:@"parentNode"]; _parent = parent; [self didChangeValueForKey:@"parentNode"];
}
- (NSArray *)childNodes { return _children.snapshot; }
- (NSMutableArray *)mutableChildNodes { return _children; }
// The indexed relationship is also used by subclasses that wrap superclass
// accessors with their own locking or lazy-loading behavior. Keep these on the
// backing collection: calling self.childNodes here can reenter such a wrapper.
- (NSUInteger)countOfSubNodes { return _children.count; }
- (NSTreeNode *)objectInSubNodesAtIndex:(NSUInteger)index { return [_children objectAtIndex:index]; }
- (NSArray *)subNodesAtIndexes:(NSIndexSet *)indexes { return [_children objectsAtIndexes:indexes]; }
- (void)getSubNodes:(NSTreeNode * __unsafe_unretained [])nodes range:(NSRange)range {
    [_children getObjects:nodes range:range];
}
- (void)insertObject:(NSTreeNode *)node inSubNodesAtIndex:(NSUInteger)index {
    [_children insertObject:node atIndex:index];
}
- (void)insertSubNodes:(NSArray *)nodes atIndexes:(NSIndexSet *)indexes {
    [_children insertObjects:nodes atIndexes:indexes];
}
- (void)removeObjectFromSubNodesAtIndex:(NSUInteger)index { [_children removeObjectAtIndex:index]; }
- (void)removeSubNodesAtIndexes:(NSIndexSet *)indexes { [_children removeObjectsAtIndexes:indexes]; }
- (void)replaceObjectInSubNodesAtIndex:(NSUInteger)index withObject:(NSTreeNode *)node {
    [_children replaceObjectAtIndex:index withObject:node];
}
- (void)replaceSubNodesAtIndexes:(NSIndexSet *)indexes withSubNodes:(NSArray *)nodes {
    [_children replaceObjectsAtIndexes:indexes withObjects:nodes];
}
- (BOOL)isLeaf { return _children.count == 0; }
- (NSIndexPath *)indexPath {
    NSIndexPath *root = [NSIndexPath indexPathWithIndexes:NULL length:0];
    NSTreeNode *parent = _parent;
    if (!parent) return root;
    NSUInteger index = [parent->_children indexOfObjectIdenticalTo:self];
    return index == NSNotFound ? root : [parent.indexPath indexPathByAddingIndex:index];
}
- (NSTreeNode *)descendantNodeAtIndexPath:(NSIndexPath *)path {
    if (![path isKindOfClass:NSIndexPath.class]) return nil;
    NSTreeNode *node = self;
    for (NSUInteger i=0;i<path.length;++i) {
        NSUInteger child = [path indexAtPosition:i];
        if (child >= node->_children.count) return nil;
        node = node->_children[child];
    }
    return node;
}
- (void)sortWithSortDescriptors:(NSArray *)sortDescriptors recursively:(BOOL)recursive {
    NSArray *sorted = [self.childNodes sortedArrayUsingComparator:^NSComparisonResult(NSTreeNode *first,NSTreeNode *second) {
        for (NSSortDescriptor *descriptor in sortDescriptors) {
            NSComparisonResult result = [descriptor compareObject:first.representedObject toObject:second.representedObject];
            if (result != NSOrderedSame) return result;
        }
        return NSOrderedSame;
    }];
    [_children reorder:sorted];
    if (recursive) for (NSTreeNode *child in sorted) [child sortWithSortDescriptors:sortDescriptors recursively:YES];
}
- (void)dealloc { [_children release]; [_representedObject release]; [super dealloc]; }
@end
