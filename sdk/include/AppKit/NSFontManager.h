/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSFont.h>
typedef NSUInteger NSFontTraitMask;
enum { NSItalicFontMask = 1, NSBoldFontMask = 2, NSUnboldFontMask = 4, NSUnitalicFontMask = 1 << 24 };
@interface NSFontManager : NSObject
+ (NSFontManager *)sharedFontManager;
+ (void)setFontPanelFactory:(Class)factory;
- (NSInteger)weightOfFont:(NSFont *)font;
- (NSFont *)convertWeight:(BOOL)up ofFont:(NSFont *)font;
@property(weak) id target;
@property SEL action;
@property(readonly) NSFont *selectedFont;
@property(readonly) BOOL isMultiple;
@property(readonly, copy) NSArray<NSString *> *availableFontFamilies;
- (NSString *)localizedNameForFamily:(NSString *)family face:(NSString *)face;
- (void)setSelectedFont:(NSFont *)font isMultiple:(BOOL)multiple;
- (NSFontTraitMask)traitsOfFont:(NSFont *)font;
- (NSFont *)convertFont:(NSFont *)font toHaveTrait:(NSFontTraitMask)trait;
- (NSFont *)convertFont:(NSFont *)font toNotHaveTrait:(NSFontTraitMask)trait;
- (NSFont *)convertFont:(NSFont *)font;
- (NSFont *)convertFont:(NSFont *)font toSize:(CGFloat)size;
@end
