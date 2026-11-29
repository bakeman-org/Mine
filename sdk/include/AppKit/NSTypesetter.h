/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSLayoutManager.h>
@interface NSTypesetter : NSObject
+ (NSTypesetter *)sharedSystemTypesetter;
+ (NSTypesetter *)sharedSystemTypesetterForBehavior:(NSInteger)behavior;
@property BOOL usesFontLeading, bidiProcessingEnabled;
- (void)layoutGlyphsInLayoutManager:(NSLayoutManager *)manager startingAtGlyphIndex:(NSUInteger)start
          maxNumberOfLineFragments:(NSUInteger)limit nextGlyphIndex:(NSUInteger *)next;
- (CGFloat)baselineOffsetInLayoutManager:(NSLayoutManager *)manager glyphIndex:(NSUInteger)index;
@end
@interface NSATSTypesetter : NSTypesetter @end
