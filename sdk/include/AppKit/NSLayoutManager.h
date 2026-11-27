/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSTextContainer.h>
#import <AppKit/NSTextStorage.h>
@interface NSLayoutManager : NSObject
@property(readonly, assign) NSTextStorage *textStorage;
@property(readonly, copy) NSArray<NSTextContainer *> *textContainers;
- (void)addTextContainer:(NSTextContainer *)container;
- (void)removeTextContainerAtIndex:(NSUInteger)index;
@property(readonly) NSUInteger numberOfGlyphs;
- (NSRange)glyphRangeForTextContainer:(NSTextContainer *)container;
- (NSRect)lineFragmentRectForGlyphAtIndex:(NSUInteger)index effectiveRange:(NSRangePointer)range;
- (NSRange)characterRangeForGlyphRange:(NSRange)range actualGlyphRange:(NSRangePointer)actual;
@end
