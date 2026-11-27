/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSArray.h>
#import <Foundation/NSString.h>

FOUNDATION_EXPORT NSString *const NSUndoManagerCheckpointNotification,*const NSUndoManagerDidOpenUndoGroupNotification,*const NSUndoManagerWillCloseUndoGroupNotification,*const NSUndoManagerDidCloseUndoGroupNotification,*const NSUndoManagerWillUndoChangeNotification,*const NSUndoManagerDidUndoChangeNotification,*const NSUndoManagerWillRedoChangeNotification,*const NSUndoManagerDidRedoChangeNotification,*const NSUndoManagerGroupIsDiscardableKey;
@interface NSUndoManager : NSObject
- (void)beginUndoGrouping;
- (void)endUndoGrouping;
@property(readonly) NSInteger groupingLevel;
@property(nonatomic) BOOL groupsByEvent;
@property(nonatomic) NSUInteger levelsOfUndo;
@property(copy) NSArray *runLoopModes;
@property(readonly) BOOL canUndo,canRedo;
@property(readonly,getter=isUndoing) BOOL undoing;
@property(readonly,getter=isRedoing) BOOL redoing;
@property(readonly,getter=isUndoRegistrationEnabled) BOOL undoRegistrationEnabled;
- (void)disableUndoRegistration;
- (void)enableUndoRegistration;
- (void)registerUndoWithTarget:(id)target selector:(SEL)selector object:(id)object;
- (void)registerUndoWithTarget:(id)target handler:(void (^)(id target))handler;
- (id)prepareWithInvocationTarget:(id)target;
- (void)undo;
- (void)redo;
- (void)undoNestedGroup;
- (void)removeAllActions;
- (void)removeAllActionsWithTarget:(id)target;
- (void)setActionName:(NSString *)name;
@property(readonly,copy) NSString *undoActionName,*redoActionName,*undoMenuItemTitle,*redoMenuItemTitle;
- (NSString *)undoMenuItemTitleForUndoActionName:(NSString *)name;
- (NSString *)redoMenuItemTitleForUndoActionName:(NSString *)name;
- (void)setActionIsDiscardable:(BOOL)discardable;
@property(readonly) BOOL undoActionIsDiscardable,redoActionIsDiscardable;
@end
