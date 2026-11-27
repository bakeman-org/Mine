/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSControl.h>
@class NSColor,NSMenu;
typedef NSInteger NSPathStyle;
enum { NSPathStyleStandard=0,NSPathStyleNavigationBar=1,NSPathStylePopUp=2 };
@interface NSPathComponentCell : NSCell
@property(copy) NSURL *URL;
@property(nonatomic,copy) NSAttributedString *attributedStringValue;
@end
@interface NSPathControlItem : NSObject
@property(copy) NSURL *URL;
@property(copy) NSString *title;
@property(copy) NSAttributedString *attributedTitle;
@property(retain) NSImage *image;
@end
@interface NSPathCell : NSActionCell
+ (Class)pathComponentCellClass;
@property(nonatomic,copy) NSURL *URL;
@property(nonatomic,copy) NSArray<NSPathComponentCell *> *pathComponentCells;
@property(nonatomic,readonly) NSPathComponentCell *clickedPathComponentCell;
@property(nonatomic) NSPathStyle pathStyle;
@property(nonatomic,copy) NSArray<NSString *> *allowedTypes;
@property(nonatomic,assign) id delegate;
@property(nonatomic) SEL doubleAction;
@property(nonatomic,copy) NSColor *backgroundColor;
@property(nonatomic,copy) NSString *placeholderString;
@property(nonatomic,copy) NSAttributedString *placeholderAttributedString;
- (NSRect)rectOfPathComponentCell:(NSPathComponentCell *)cell withFrame:(NSRect)frame inView:(NSView *)view;
- (NSPathComponentCell *)pathComponentCellAtPoint:(NSPoint)point withFrame:(NSRect)frame inView:(NSView *)view;
@end
@interface NSPathControl : NSControl
@property(nonatomic,copy) NSURL *URL;
@property(nonatomic,copy) NSArray<NSPathComponentCell *> *pathComponentCells;
@property(nonatomic,readonly) NSPathComponentCell *clickedPathComponentCell;
@property(nonatomic,copy) NSArray<NSPathControlItem *> *pathItems;
@property(nonatomic,readonly) NSPathControlItem *clickedPathItem;
@property(nonatomic) NSPathStyle pathStyle;
@property(nonatomic,copy) NSArray<NSString *> *allowedTypes;
@property(nonatomic,assign) id delegate;
@property(nonatomic) SEL doubleAction;
@property(nonatomic,copy) NSColor *backgroundColor;
@property(nonatomic,copy) NSString *placeholderString;
@property(nonatomic,copy) NSAttributedString *placeholderAttributedString;
@property(nonatomic,getter=isEditable) BOOL editable;
- (void)setDraggingSourceOperationMask:(NSUInteger)mask forLocal:(BOOL)local;
@end
