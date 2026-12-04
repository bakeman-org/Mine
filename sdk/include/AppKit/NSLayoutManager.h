/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSTextContainer.h>
#import <AppKit/NSTextStorage.h>
@class NSFont, NSTypesetter;
@interface NSLayoutManager : NSObject
- (NSTypesetter *)typesetter;
@property(nonatomic) NSInteger typesetterBehavior;
- (void)ensureLayoutForTextContainer:(NSTextContainer *)container;
- (void)ensureLayoutForBoundingRect:(NSRect)rect inTextContainer:(NSTextContainer *)container;
- (void)ensureLayoutForCharacterRange:(NSRange)range;
- (void)ensureLayoutForGlyphRange:(NSRange)range;
- (CGFloat)defaultBaselineOffsetForFont:(NSFont *)font;
- (CGFloat)defaultLineHeightForFont:(NSFont *)font;
- (void)setHyphenationFactor:(float)factor;
- (NSRect)usedRectForTextContainer:(NSTextContainer *)container;
- (NSRect)extraLineFragmentRect;
- (NSUInteger)glyphIndexForCharacterAtIndex:(NSUInteger)index;
@property(readonly, assign) NSTextStorage *textStorage;
@property(readonly, copy) NSArray<NSTextContainer *> *textContainers;
- (void)addTextContainer:(NSTextContainer *)container;
- (void)removeTextContainerAtIndex:(NSUInteger)index;
@property(readonly) NSUInteger numberOfGlyphs;
- (NSRange)glyphRangeForTextContainer:(NSTextContainer *)container;
- (NSRect)lineFragmentRectForGlyphAtIndex:(NSUInteger)index effectiveRange:(NSRangePointer)range;
- (NSRange)characterRangeForGlyphRange:(NSRange)range actualGlyphRange:(NSRangePointer)actual;
@end
