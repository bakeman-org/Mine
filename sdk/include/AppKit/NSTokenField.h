/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSTextField.h>
#import <AppKit/NSTextAttachment.h>
@class NSTokenField;
typedef NSUInteger NSTokenStyle;
enum { NSDefaultTokenStyle, NSPlainTextTokenStyle, NSRoundedTokenStyle, NSSquaredTokenStyle };
@protocol NSTokenFieldDelegate <NSTextFieldDelegate>
@optional
- (NSString *)tokenField:(NSTokenField *)field displayStringForRepresentedObject:(id)object;
- (NSString *)tokenField:(NSTokenField *)field editingStringForRepresentedObject:(id)object;
- (id)tokenField:(NSTokenField *)field representedObjectForEditingString:(NSString *)string;
- (NSArray *)tokenField:(NSTokenField *)field shouldAddObjects:(NSArray *)objects atIndex:(NSUInteger)index;
- (NSArray<NSString *> *)tokenField:(NSTokenField *)field completionsForSubstring:(NSString *)substring
                       indexOfToken:(NSInteger)tokenIndex indexOfSelectedItem:(NSInteger *)selected;
- (NSTokenStyle)tokenField:(NSTokenField *)field styleForRepresentedObject:(id)object;
@end

@interface NSTokenAttachmentCell : NSTextAttachmentCell {
@protected
    uint32_t _tacFlags;
}
@property(nonatomic,retain) NSMenu *menu;
@property(nonatomic) CGFloat fixedWidth;
@property(nonatomic) NSTokenStyle tokenStyle;
- (NSRect)titleRectForBounds:(NSRect)bounds;
- (NSRect)pullDownRectForBounds:(NSRect)bounds;
- (NSColor *)tokenBackgroundColor;
- (NSColor *)tokenForegroundColor;
- (NSImage *)dragImage;
@end
@interface NSTokenAttachment : NSTextAttachment
- (instancetype)initWithRepresentedObject:(id)object;
@property(nonatomic,retain) id representedObject;
@property(nonatomic,copy) NSString *displayString;
@end
@interface NSTokenFieldCell : NSTextFieldCell
@property(nonatomic) NSTokenStyle tokenStyle;
@property(nonatomic) NSTimeInterval completionDelay;
@property(nonatomic, copy) NSCharacterSet *tokenizingCharacterSet;
+ (NSTimeInterval)defaultCompletionDelay;
+ (NSCharacterSet *)defaultTokenizingCharacterSet;
@end
@interface NSTokenField : NSTextField
@property(nonatomic) NSTokenStyle tokenStyle;
@property(nonatomic) NSTimeInterval completionDelay;
@property(nonatomic, copy) NSCharacterSet *tokenizingCharacterSet;
@property(nonatomic, assign) id<NSTokenFieldDelegate> delegate;
+ (NSTimeInterval)defaultCompletionDelay;
+ (NSCharacterSet *)defaultTokenizingCharacterSet;
@end
