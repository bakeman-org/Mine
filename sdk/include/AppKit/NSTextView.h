/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSFont.h>
#import <AppKit/NSView.h>
#import <AppKit/NSTextStorage.h>
@class NSColor, NSLayoutManager, NSTextContainer;
typedef NSInteger NSTextMovement;
enum { NSIllegalTextMovement=0, NSOtherTextMovement=0, NSReturnTextMovement=0x10,
       NSTabTextMovement=0x11, NSBacktabTextMovement=0x12, NSLeftTextMovement=0x13,
       NSRightTextMovement=0x14, NSUpTextMovement=0x15, NSDownTextMovement=0x16,
       NSCancelTextMovement=0x17 };
typedef NSInteger NSTextAlignment, NSLineBreakMode;
enum {
    NSTextAlignmentLeft = 0,
    NSTextAlignmentRight = 1,
    NSTextAlignmentCenter = 2,
    NSTextAlignmentJustified = 3,
    NSTextAlignmentNatural = 4
};
enum {
    NSLineBreakByWordWrapping = 0,
    NSLineBreakByCharWrapping = 1,
    NSLineBreakByClipping = 2,
    NSLineBreakByTruncatingHead = 3,
    NSLineBreakByTruncatingTail = 4,
    NSLineBreakByTruncatingMiddle = 5
};
FOUNDATION_EXPORT NSNotificationName const NSTextDidBeginEditingNotification,
    NSTextDidChangeNotification, NSTextDidEndEditingNotification;
@interface NSText : NSView
@property(nonatomic, copy) NSString *string;
@property(nonatomic, getter=isEditable) BOOL editable;
@property(nonatomic, getter=isSelectable) BOOL selectable;
@property(nonatomic, getter=isFieldEditor) BOOL fieldEditor;
@property(nonatomic, getter=isRichText) BOOL richText;
@property(nonatomic) NSRange selectedRange;
@property(nonatomic, retain) NSFont *font;
@property(nonatomic, retain) NSColor *textColor, *backgroundColor;
@property(nonatomic) BOOL drawsBackground;
@property(nonatomic) NSTextAlignment alignment;
@property(nonatomic, getter=isHorizontallyResizable) BOOL horizontallyResizable;
@property(nonatomic, getter=isVerticallyResizable) BOOL verticallyResizable;
@property(nonatomic) NSSize minSize, maxSize;
@property(nonatomic, assign) id delegate;
- (void)selectAll:(id)sender;
- (void)replaceCharactersInRange:(NSRange)range withString:(NSString *)string;
@end
@interface NSTextView : NSText
- (void)copy:(id)sender;
- (void)cut:(id)sender;
- (void)paste:(id)sender;
@property(nonatomic,getter=isAutomaticTextCompletionEnabled) BOOL automaticTextCompletionEnabled;
@property(readonly) NSRange rangeForUserCompletion;
- (NSArray<NSString *> *)completionsForPartialWordRange:(NSRange)range indexOfSelectedItem:(NSInteger *)index;
- (void)complete:(id)sender;
@property(nonatomic, getter=isAutomaticSpellingCorrectionEnabled) BOOL automaticSpellingCorrectionEnabled;
@property(readonly, retain) NSTextStorage *textStorage;
@property(readonly, retain) NSLayoutManager *layoutManager;
@property(readonly, retain) NSTextContainer *textContainer;
- (void)sizeToFit;
@property(readonly) BOOL hasMarkedText;
@property(readonly) NSRange markedRange;
@property(nonatomic) NSSize textContainerInset;
@property(nonatomic, copy) NSDictionary *typingAttributes;
- (void)insertText:(id)text;
- (void)insertText:(id)text replacementRange:(NSRange)range;
- (void)setMarkedText:(id)text selectedRange:(NSRange)selection replacementRange:(NSRange)range;
- (void)unmarkText;
- (NSAttributedString *)attributedSubstringForProposedRange:(NSRange)range
                                                actualRange:(NSRange *)actual;
- (void)deleteBackward:(id)sender;
- (void)deleteForward:(id)sender;
- (void)moveToBeginningOfDocument:(id)sender;
- (void)moveToEndOfDocument:(id)sender;
- (void)moveLeft:(id)sender;
- (void)moveRight:(id)sender;
- (void)insertNewline:(id)sender;
- (void)insertTab:(id)sender;
- (void)insertBacktab:(id)sender;
@end
