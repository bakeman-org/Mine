/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSController.h>
@interface NSObjectController : NSController {
@protected
    id _content;
    Class _objectClass;
    BOOL _editable;
    NSArray *_declaredKeys;
}
@property(readonly) id selection;
- (instancetype)initWithContent:(id)content;
- (instancetype)initWithCoder:(NSCoder *)coder;
@property(retain) id content;
@property Class objectClass;
@property(getter=isEditable) BOOL editable;
@property(readonly,copy) NSArray *selectedObjects;
@property(readonly) BOOL canAdd, canRemove;
- (id)newObject;
- (void)addObject:(id)object;
- (void)removeObject:(id)object;
- (void)add:(id)sender;
- (void)remove:(id)sender;
@end
