/* SPDX-License-Identifier: MIT -- committed-keyboard input; external IME transport is separate. */
#pragma once
#import <AppKit/NSResponder.h>
#import <AppKit/NSEvent.h>
FOUNDATION_EXPORT NSString *const NSAllRomanInputSourcesLocaleIdentifier;
@protocol NSTextInputClient <NSObject>
- (void)insertText:(id)text replacementRange:(NSRange)replacementRange;
- (void)doCommandBySelector:(SEL)selector;
- (BOOL)hasMarkedText;
- (NSRange)markedRange;
- (NSRange)selectedRange;
- (void)setMarkedText:(id)text selectedRange:(NSRange)selectedRange replacementRange:(NSRange)replacementRange;
- (void)unmarkText;
- (NSArray *)validAttributesForMarkedText;
- (NSAttributedString *)attributedSubstringForProposedRange:(NSRange)range actualRange:(NSRangePointer)actualRange;
- (NSUInteger)characterIndexForPoint:(NSPoint)point;
- (NSRect)firstRectForCharacterRange:(NSRange)range actualRange:(NSRangePointer)actualRange;
@end
@interface NSTextInputContext : NSObject
+ (NSTextInputContext *)currentInputContext;
- (instancetype)initWithClient:(id<NSTextInputClient>)client;
@property(readonly,weak) id<NSTextInputClient> client;
@property BOOL acceptsGlyphInfo;
@property(copy) NSArray *allowedInputSourceLocales;
- (void)activate;
- (void)deactivate;
- (BOOL)handleEvent:(NSEvent *)event;
- (void)discardMarkedText;
- (void)invalidateCharacterCoordinates;
@end
@interface NSResponder (MineTextInputContext)
@property(readonly) NSTextInputContext *inputContext;
@end
