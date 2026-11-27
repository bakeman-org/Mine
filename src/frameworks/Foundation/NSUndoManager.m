/* SPDX-License-Identifier: MIT -- original reversible operation groups over RunLoop and NSInvocation. */
#import <Foundation/Foundation.h>
#import <Foundation/NSUndoManager.h>
#import "FoundationPrivate.h"
#import <objc/message.h>
#import <Block.h>
#include <stdlib.h>
NSString *const NSUndoManagerCheckpointNotification=@"NSUndoManagerCheckpointNotification",*const NSUndoManagerDidOpenUndoGroupNotification=@"NSUndoManagerDidOpenUndoGroupNotification",*const NSUndoManagerWillCloseUndoGroupNotification=@"NSUndoManagerWillCloseUndoGroupNotification",*const NSUndoManagerDidCloseUndoGroupNotification=@"NSUndoManagerDidCloseUndoGroupNotification",*const NSUndoManagerWillUndoChangeNotification=@"NSUndoManagerWillUndoChangeNotification",*const NSUndoManagerDidUndoChangeNotification=@"NSUndoManagerDidUndoChangeNotification",*const NSUndoManagerWillRedoChangeNotification=@"NSUndoManagerWillRedoChangeNotification",*const NSUndoManagerDidRedoChangeNotification=@"NSUndoManagerDidRedoChangeNotification",*const NSUndoManagerGroupIsDiscardableKey=@"NSUndoManagerGroupIsDiscardableKey";
@interface MineUndoOperation:NSObject {
@public __unsafe_unretained id target;SEL selector;id object;NSInvocation *invocation;void (^handler)(id);
}
- (void)invoke;
@end
@implementation MineUndoOperation
- (void)invoke{if(invocation){@try{[invocation invokeWithTarget:target];}@finally{invocation.target=nil;}}else if(handler)handler(target);else ((void(*)(id,SEL,id))objc_msgSend)(target,selector,object);}
- (void)dealloc{[object release];[invocation release];if(handler)Block_release(handler);[super dealloc];}
@end
@interface MineUndoGroup:NSObject {
@public NSMutableArray *actions;NSString *name;BOOL discardable;
}
@end
@implementation MineUndoGroup
- (instancetype)init{if((self=[super init])){actions=[NSMutableArray new];name=[@""copy];}return self;}
- (void)dealloc{[actions release];[name release];[super dealloc];}
@end
@interface NSUndoManager (MineUndoPrivate)
- (void)mineRegisterOperation:(MineUndoOperation *)operation;
- (void)mineRegisterInvocation:(NSInvocation *)invocation target:(id)target;
- (void)mineCloseEventGroup:(id)unused;
@end
@interface MineUndoProxy:NSProxy {
 NSUndoManager *_manager;__unsafe_unretained id _target;
}
- (instancetype)initWithManager:(NSUndoManager *)manager target:(id)target;
@end
@implementation MineUndoProxy
- (instancetype)initWithManager:(NSUndoManager *)manager target:(id)target{_manager=[manager retain];_target=target;return self;}
- (NSMethodSignature *)methodSignatureForSelector:(SEL)selector{return [_target methodSignatureForSelector:selector];}
- (void)forwardInvocation:(NSInvocation *)invocation{[_manager mineRegisterInvocation:invocation target:_target];NSUInteger size=invocation.methodSignature.methodReturnLength;if(size){void *zero=calloc(1,size);if(!zero)mineRaise(NSMallocException,@"Undo proxy return allocation failed");[invocation setReturnValue:zero];free(zero);}}
- (void)dealloc{[_manager release];[super dealloc];}
@end
static BOOL hasActions(MineUndoGroup *group){for(id action in group->actions)if([action isKindOfClass:MineUndoGroup.class]?hasActions(action):YES)return YES;return NO;}
static void invokeGroup(MineUndoGroup *group){for(id action in [[[group->actions copy]autorelease] reverseObjectEnumerator])if([action isKindOfClass:MineUndoGroup.class])invokeGroup(action);else [action invoke];}
static void removeTarget(MineUndoGroup *group,id target){for(id action in [[group->actions copy]autorelease]){if([action isKindOfClass:MineUndoGroup.class]){removeTarget(action,target);if(!hasActions(action))[group->actions removeObjectIdenticalTo:action];}else if(((MineUndoOperation *)action)->target==target)[group->actions removeObjectIdenticalTo:action];}}
@implementation NSUndoManager {
 NSMutableArray *_undoStack,*_redoStack,*_groups;NSUInteger _disabled;BOOL _undoing,_redoing,_automaticGroup,_eventScheduled;
}
- (instancetype)init{if((self=[super init])){_undoStack=[NSMutableArray new];_redoStack=[NSMutableArray new];_groups=[NSMutableArray new];_groupsByEvent=YES;_runLoopModes=[@[NSDefaultRunLoopMode]copy];}return self;}
- (void)mineNotify:(NSString *)name{[NSNotificationCenter.defaultCenter postNotificationName:name object:self];}
- (NSInteger)groupingLevel{return _groups.count;}
- (BOOL)isUndoing{return _undoing;}
- (BOOL)isRedoing{return _redoing;}
- (BOOL)isUndoRegistrationEnabled{return !_disabled;}
- (void)disableUndoRegistration{++_disabled;}
- (void)enableUndoRegistration{if(!_disabled)mineRaise(NSInternalInconsistencyException,@"Unbalanced enableUndoRegistration");--_disabled;}
- (void)beginUndoGrouping{[self mineNotify:NSUndoManagerCheckpointNotification];MineUndoGroup *group=[[[MineUndoGroup alloc]init]autorelease];[_groups addObject:group];[self mineNotify:NSUndoManagerDidOpenUndoGroupNotification];}
- (void)mineTrim{if(!_levelsOfUndo)return;while(_undoStack.count>_levelsOfUndo)[_undoStack removeObjectAtIndex:0];while(_redoStack.count>_levelsOfUndo)[_redoStack removeObjectAtIndex:0];}
- (void)setLevelsOfUndo:(NSUInteger)value{_levelsOfUndo=value;[self mineTrim];}
- (void)endUndoGrouping{if(!_groups.count)mineRaise(NSInternalInconsistencyException,@"Unbalanced endUndoGrouping");[self mineNotify:NSUndoManagerWillCloseUndoGroupNotification];MineUndoGroup *group=[[_groups.lastObject retain]autorelease];[_groups removeLastObject];if(hasActions(group)){if(_groups.count){MineUndoGroup *parent=_groups.lastObject;[parent->actions addObject:group];}else{[(_undoing?_redoStack:_undoStack)addObject:group];if(!_undoing&&!_redoing)[_redoStack removeAllObjects];[self mineTrim];}}if(!_groups.count)_automaticGroup=NO;[self mineNotify:NSUndoManagerDidCloseUndoGroupNotification];}
- (void)mineCloseEventGroup:(id)unused{(void)unused;_eventScheduled=NO;if(_automaticGroup){if(_groups.count!=1)mineRaise(NSInternalInconsistencyException,@"Nested undo group remains open at the end of an event");[self endUndoGrouping];}}
- (void)setGroupsByEvent:(BOOL)value{if(value==_groupsByEvent)return;if(!value&&_automaticGroup&&_groups.count==1)[self endUndoGrouping];_groupsByEvent=value;}
- (void)mineRegisterOperation:(MineUndoOperation *)operation{if(_disabled)return;if(!_groups.count){if(!_groupsByEvent&&!_undoing&&!_redoing)mineRaise(NSInternalInconsistencyException,@"Undo registration requires a group");[self beginUndoGrouping];_automaticGroup=YES;if(!_undoing&&!_redoing&&!_eventScheduled){_eventScheduled=YES;[self performSelector:@selector(mineCloseEventGroup:) withObject:nil afterDelay:0 inModes:_runLoopModes];}}MineUndoGroup *group=_groups.lastObject;[group->actions addObject:operation];if(!_undoing&&!_redoing)[_redoStack removeAllObjects];}
- (void)registerUndoWithTarget:(id)target selector:(SEL)selector object:(id)object{if(_disabled)return;if(!target||!selector)mineRaise(NSInvalidArgumentException,@"Undo registration requires a target and selector");NSMethodSignature *signature=[target methodSignatureForSelector:selector];if(!signature||signature.numberOfArguments!=3)mineRaise(NSInvalidArgumentException,@"Selector undo requires exactly one object argument");MineUndoOperation *operation=[[[MineUndoOperation alloc]init]autorelease];operation->target=target;operation->selector=selector;operation->object=[object retain];[self mineRegisterOperation:operation];}
- (void)registerUndoWithTarget:(id)target handler:(void (^)(id))handler{if(_disabled)return;if(!target||!handler)mineRaise(NSInvalidArgumentException,@"Undo registration requires a target and handler");MineUndoOperation *operation=[[[MineUndoOperation alloc]init]autorelease];operation->target=target;operation->handler=Block_copy(handler);[self mineRegisterOperation:operation];}
- (id)prepareWithInvocationTarget:(id)target{if(!target)mineRaise(NSInvalidArgumentException,@"Undo invocation requires a target");return [[[MineUndoProxy alloc]initWithManager:self target:target]autorelease];}
- (void)mineRegisterInvocation:(NSInvocation *)invocation target:(id)target{if(_disabled)return;invocation.target=nil;[invocation retainArguments];MineUndoOperation *operation=[[[MineUndoOperation alloc]init]autorelease];operation->target=target;operation->invocation=[invocation retain];[self mineRegisterOperation:operation];}
- (BOOL)canUndo{for(MineUndoGroup *group in _groups)if(hasActions(group))return YES;return _undoStack.count!=0;}
- (BOOL)canRedo{return _redoStack.count!=0;}
- (MineUndoGroup *)mineUndoTop{for(MineUndoGroup *group in _groups.reverseObjectEnumerator)if(hasActions(group))return group;return _undoStack.lastObject;}
- (NSString *)undoActionName{return [self mineUndoTop]?[[[self mineUndoTop]->name copy]autorelease]:@"";}
- (NSString *)redoActionName{MineUndoGroup *group=_redoStack.lastObject;return group?[[group->name copy]autorelease]:@"";}
- (void)setActionName:(NSString *)value{MineUndoGroup *group=_groups.lastObject;if(!group)group=(_undoing?_redoStack:_undoStack).lastObject;if(group){[group->name release];group->name=[(value?:@"")copy];}}
- (void)setActionIsDiscardable:(BOOL)value{MineUndoGroup *group=_groups.lastObject?:_undoStack.lastObject;if(group)group->discardable=value;}
- (BOOL)undoActionIsDiscardable{MineUndoGroup *group=[self mineUndoTop];return group&&group->discardable;}
- (BOOL)redoActionIsDiscardable{MineUndoGroup *group=_redoStack.lastObject;return group&&group->discardable;}
- (NSString *)undoMenuItemTitleForUndoActionName:(NSString *)name{return name.length?[NSString stringWithFormat:@"Undo %@",name]:@"Undo";}
- (NSString *)redoMenuItemTitleForUndoActionName:(NSString *)name{return name.length?[NSString stringWithFormat:@"Redo %@",name]:@"Redo";}
- (NSString *)undoMenuItemTitle{return [self undoMenuItemTitleForUndoActionName:self.undoActionName];}
- (NSString *)redoMenuItemTitle{return [self redoMenuItemTitleForUndoActionName:self.redoActionName];}
- (void)minePerformGroup:(MineUndoGroup *)group redo:(BOOL)redo{if(_undoing||_redoing)mineRaise(NSInternalInconsistencyException,@"Recursive undo or redo");NSMutableArray *outer=_groups;_groups=[NSMutableArray new];BOOL automatic=_automaticGroup;_automaticGroup=NO;_undoing=!redo;_redoing=redo;[self mineNotify:redo?NSUndoManagerWillRedoChangeNotification:NSUndoManagerWillUndoChangeNotification];[self beginUndoGrouping];[self setActionName:group->name];[self setActionIsDiscardable:group->discardable];@try{invokeGroup(group);}@finally{while(_groups.count)[self endUndoGrouping];[_groups release];_groups=outer;_automaticGroup=automatic;_undoing=_redoing=NO;}[self mineNotify:redo?NSUndoManagerDidRedoChangeNotification:NSUndoManagerDidUndoChangeNotification];}
- (void)undo{if(_groups.count){if(_automaticGroup&&_groups.count==1)[self endUndoGrouping];else mineRaise(NSInternalInconsistencyException,@"Undo called while an explicit group remains open");}if(!_undoStack.count)return;MineUndoGroup *group=[[_undoStack.lastObject retain]autorelease];[_undoStack removeLastObject];[self minePerformGroup:group redo:NO];}
- (void)redo{if(_groups.count){if(_automaticGroup&&_groups.count==1)[self endUndoGrouping];else mineRaise(NSInternalInconsistencyException,@"Redo called while an explicit group remains open");}if(!_redoStack.count)return;MineUndoGroup *group=[[_redoStack.lastObject retain]autorelease];[_redoStack removeLastObject];[self minePerformGroup:group redo:YES];}
- (void)undoNestedGroup{if(!_groups.count){[self undo];return;}MineUndoGroup *group=[[_groups.lastObject retain]autorelease];[_groups removeLastObject];if(!_groups.count)_automaticGroup=NO;[self minePerformGroup:group redo:NO];}
- (void)removeAllActions{[_undoStack removeAllObjects];[_redoStack removeAllObjects];for(MineUndoGroup *group in _groups)[group->actions removeAllObjects];}
- (void)removeAllActionsWithTarget:(id)target{for(NSMutableArray *stack in @[_undoStack,_redoStack,_groups])for(MineUndoGroup *group in [[stack copy]autorelease]){removeTarget(group,target);if(stack!=_groups&&!hasActions(group))[stack removeObjectIdenticalTo:group];}}
- (void)dealloc{[NSObject cancelPreviousPerformRequestsWithTarget:self];[_undoStack release];[_redoStack release];[_groups release];[_runLoopModes release];[super dealloc];}
@end
