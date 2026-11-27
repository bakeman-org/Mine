/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>
@protocol NSEditor <NSObject>
- (void)discardEditing;
- (BOOL)commitEditing;
@end
@protocol NSEditorRegistration <NSObject>
- (void)objectDidBeginEditing:(id<NSEditor>)editor;
- (void)objectDidEndEditing:(id<NSEditor>)editor;
@end
@interface NSController : NSObject <NSEditorRegistration>
@property(readonly,getter=isEditing) BOOL editing;
- (BOOL)commitEditing;
- (void)discardEditing;
@end
