/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>
FOUNDATION_EXPORT NSString *const NSFontAttributeName, *const NSForegroundColorAttributeName;
FOUNDATION_EXPORT NSString *const NSSuperscriptAttributeName;
typedef NSUInteger NSStringDrawingOptions;
enum {
    NSStringDrawingUsesLineFragmentOrigin = 1 << 0,
    NSStringDrawingUsesFontLeading = 1 << 1,
    NSStringDrawingDisableScreenFontSubstitution = 1 << 2,
    NSStringDrawingUsesDeviceMetrics = 1 << 3,
    NSStringDrawingOneShot = 1 << 4,
    NSStringDrawingTruncatesLastVisibleLine = 1 << 5
};
@interface NSAttributedString (NSAttributedStringDrawing)
@property(readonly) NSSize size;
- (void)drawAtPoint:(NSPoint)point;
- (void)drawInRect:(NSRect)rect;
- (NSRect)boundingRectWithSize:(NSSize)size options:(NSStringDrawingOptions)options;
@end
@interface NSMutableAttributedString (NSScriptingTextSuite)
- (void)superscriptRange:(NSRange)range;
- (void)subscriptRange:(NSRange)range;
- (void)unscriptRange:(NSRange)range;
@end
typedef CGFloat NSFontWeight;
FOUNDATION_EXPORT const NSFontWeight NSFontWeightUltraLight, NSFontWeightThin, NSFontWeightLight,
    NSFontWeightRegular, NSFontWeightMedium, NSFontWeightSemibold, NSFontWeightBold,
    NSFontWeightHeavy, NSFontWeightBlack;
@class NSFontDescriptor;
@interface NSFont : NSObject <NSCopying>
- (instancetype)initWithCoder:(NSCoder *)coder;
+ (NSFont *)fontWithName:(NSString *)name size:(CGFloat)size;
+ (NSFont *)fontWithDescriptor:(NSFontDescriptor *)descriptor size:(CGFloat)size;
+ (NSFont *)fontWithDescriptor:(NSFontDescriptor *)descriptor textTransform:(NSAffineTransform *)transform;
+ (NSFont *)systemFontOfSize:(CGFloat)size;
+ (NSFont *)systemFontOfSize:(CGFloat)size weight:(NSFontWeight)weight;
+ (NSFont *)monospacedDigitSystemFontOfSize:(CGFloat)size weight:(NSFontWeight)weight;
+ (NSFont *)monospacedSystemFontOfSize:(CGFloat)size weight:(NSFontWeight)weight;
+ (NSFont *)boldSystemFontOfSize:(CGFloat)size;
+ (NSFont *)userFontOfSize:(CGFloat)size;
+ (NSFont *)userFixedPitchFontOfSize:(CGFloat)size;
+ (NSFont *)menuFontOfSize:(CGFloat)size;
+ (NSFont *)labelFontOfSize:(CGFloat)size;
+ (NSFont *)controlContentFontOfSize:(CGFloat)size;
+ (NSFont *)titleBarFontOfSize:(CGFloat)size;
+ (CGFloat)systemFontSize;
+ (CGFloat)smallSystemFontSize;
+ (CGFloat)labelFontSize;
@property(readonly, copy) NSString *fontName, *familyName, *displayName;
@property(readonly, copy) NSFontDescriptor *fontDescriptor;
@property(readonly) CGFloat pointSize, ascender, descender, leading, underlinePosition,
    underlineThickness;
@property(readonly) NSUInteger numberOfGlyphs;
@end
@interface NSString (NSStringDrawing)
- (NSSize)sizeWithAttributes:(NSDictionary *)attributes;
- (void)drawAtPoint:(NSPoint)point withAttributes:(NSDictionary *)attributes;
- (void)drawInRect:(NSRect)rect withAttributes:(NSDictionary *)attributes;
- (NSRect)boundingRectWithSize:(NSSize)size options:(NSStringDrawingOptions)options attributes:(NSDictionary *)attributes;
@end
