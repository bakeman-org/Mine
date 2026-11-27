/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSTextField.h>
#import <AppKit/NSButton.h>
@class NSMenu;
@interface NSSearchFieldCell : NSTextFieldCell
@property(nonatomic) BOOL sendsWholeSearchString, sendsSearchStringImmediately;
@property(nonatomic, retain) NSButtonCell *searchButtonCell, *cancelButtonCell;
@property(nonatomic, copy) NSMenu *searchMenuTemplate;
- (void)resetSearchButtonCell;
- (void)resetCancelButtonCell;
- (NSRect)searchTextRectForBounds:(NSRect)bounds;
- (NSRect)searchButtonRectForBounds:(NSRect)bounds;
- (NSRect)cancelButtonRectForBounds:(NSRect)bounds;
@end
@interface NSSearchField : NSTextField
@property(nonatomic) BOOL sendsWholeSearchString, sendsSearchStringImmediately;
@property(nonatomic, copy) NSMenu *searchMenuTemplate;
- (void)cancelOperation:(id)sender;
@end
