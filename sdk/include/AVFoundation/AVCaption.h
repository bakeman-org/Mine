/* SPDX-License-Identifier: MIT */
#pragma once
#import <CoreGraphics/CoreGraphics.h>
#import <CoreMedia/CoreMedia.h>
#import <Foundation/NSCoder.h>

typedef NSInteger AVCaptionUnitsType;
enum { AVCaptionUnitsTypeUnspecified, AVCaptionUnitsTypeCells, AVCaptionUnitsTypePercent };
typedef struct AVCaptionDimension { CGFloat value; AVCaptionUnitsType units; } AVCaptionDimension;
typedef struct AVCaptionPoint { AVCaptionDimension x, y; } AVCaptionPoint;
typedef struct AVCaptionSize { AVCaptionDimension width, height; } AVCaptionSize;

#ifdef __cplusplus
extern "C" {
#endif
AVCaptionDimension AVCaptionDimensionMake(CGFloat value, AVCaptionUnitsType units);
AVCaptionPoint AVCaptionPointMake(AVCaptionDimension x, AVCaptionDimension y);
AVCaptionSize AVCaptionSizeMake(AVCaptionDimension width, AVCaptionDimension height);
#ifdef __cplusplus
}
#endif

typedef NSInteger AVCaptionRegionDisplayAlignment;
enum { AVCaptionRegionDisplayAlignmentBefore, AVCaptionRegionDisplayAlignmentCenter, AVCaptionRegionDisplayAlignmentAfter };
typedef NSInteger AVCaptionRegionWritingMode;
enum { AVCaptionRegionWritingModeLeftToRightAndTopToBottom = 0, AVCaptionRegionWritingModeTopToBottomAndRightToLeft = 2 };
typedef NSInteger AVCaptionRegionScroll;
enum { AVCaptionRegionScrollNone, AVCaptionRegionScrollRollUp };
typedef NSInteger AVCaptionAnimation;
enum { AVCaptionAnimationNone, AVCaptionAnimationCharacterReveal };
typedef NSInteger AVCaptionFontWeight;
enum { AVCaptionFontWeightUnknown, AVCaptionFontWeightNormal, AVCaptionFontWeightBold };
typedef NSInteger AVCaptionFontStyle;
enum { AVCaptionFontStyleUnknown, AVCaptionFontStyleNormal, AVCaptionFontStyleItalic };
typedef NSUInteger AVCaptionDecoration;
enum {
    AVCaptionDecorationNone = 0, AVCaptionDecorationUnderline = 1 << 0,
    AVCaptionDecorationLineThrough = 1 << 1, AVCaptionDecorationOverline = 1 << 2
};
typedef NSInteger AVCaptionTextCombine;
enum {
    AVCaptionTextCombineAll = -1, AVCaptionTextCombineNone = 0, AVCaptionTextCombineOneDigit,
    AVCaptionTextCombineTwoDigits, AVCaptionTextCombineThreeDigits, AVCaptionTextCombineFourDigits
};
typedef NSInteger AVCaptionTextAlignment;
enum {
    AVCaptionTextAlignmentStart, AVCaptionTextAlignmentEnd, AVCaptionTextAlignmentCenter,
    AVCaptionTextAlignmentLeft, AVCaptionTextAlignmentRight
};
typedef NSInteger AVCaptionRubyPosition;
enum { AVCaptionRubyPositionBefore, AVCaptionRubyPositionAfter };
typedef NSInteger AVCaptionRubyAlignment;
enum {
    AVCaptionRubyAlignmentStart, AVCaptionRubyAlignmentCenter,
    AVCaptionRubyAlignmentDistributeSpaceBetween, AVCaptionRubyAlignmentDistributeSpaceAround
};

@interface AVCaptionRegion : NSObject <NSCopying, NSMutableCopying, NSSecureCoding>
@property(class, readonly) AVCaptionRegion *appleITTTopRegion, *appleITTBottomRegion,
    *appleITTLeftRegion, *appleITTRightRegion, *subRipTextBottomRegion;
@property(nonatomic, readonly, copy) NSString *identifier;
@property(nonatomic, readonly) AVCaptionPoint origin;
@property(nonatomic, readonly) AVCaptionSize size;
@property(nonatomic, readonly) AVCaptionRegionScroll scroll;
@property(nonatomic, readonly) AVCaptionRegionDisplayAlignment displayAlignment;
@property(nonatomic, readonly) AVCaptionRegionWritingMode writingMode;
@end

@interface AVMutableCaptionRegion : AVCaptionRegion
- (instancetype)initWithIdentifier:(NSString *)identifier;
@property(nonatomic) AVCaptionPoint origin;
@property(nonatomic) AVCaptionSize size;
@property(nonatomic) AVCaptionRegionScroll scroll;
@property(nonatomic) AVCaptionRegionDisplayAlignment displayAlignment;
@property(nonatomic) AVCaptionRegionWritingMode writingMode;
@end

@interface AVCaptionRuby : NSObject <NSCopying, NSSecureCoding>
- (instancetype)initWithText:(NSString *)text;
- (instancetype)initWithText:(NSString *)text position:(AVCaptionRubyPosition)position alignment:(AVCaptionRubyAlignment)alignment;
@property(nonatomic, readonly, copy) NSString *text;
@property(nonatomic, readonly) AVCaptionRubyPosition position;
@property(nonatomic, readonly) AVCaptionRubyAlignment alignment;
@end

@interface AVCaption : NSObject <NSCopying, NSMutableCopying, NSSecureCoding>
- (instancetype)initWithText:(NSString *)text timeRange:(CMTimeRange)timeRange;
@property(nonatomic, readonly, copy) NSString *text;
@property(nonatomic, readonly) CMTimeRange timeRange;
@property(nonatomic, readonly, copy) AVCaptionRegion *region;
@property(nonatomic, readonly) AVCaptionAnimation animation;
@property(nonatomic, readonly) AVCaptionTextAlignment textAlignment;
- (CGColorRef)textColorAtIndex:(NSInteger)index range:(NSRange *)range __attribute__((cf_returns_retained));
- (CGColorRef)backgroundColorAtIndex:(NSInteger)index range:(NSRange *)range __attribute__((cf_returns_retained));
- (AVCaptionFontWeight)fontWeightAtIndex:(NSInteger)index range:(NSRange *)range;
- (AVCaptionFontStyle)fontStyleAtIndex:(NSInteger)index range:(NSRange *)range;
- (AVCaptionDecoration)decorationAtIndex:(NSInteger)index range:(NSRange *)range;
- (AVCaptionTextCombine)textCombineAtIndex:(NSInteger)index range:(NSRange *)range;
- (AVCaptionRuby *)rubyAtIndex:(NSInteger)index range:(NSRange *)range;
@end

@interface AVMutableCaption : AVCaption
@property(nonatomic, copy) NSString *text;
@property(nonatomic) CMTimeRange timeRange;
@property(nonatomic, copy) AVCaptionRegion *region;
@property(nonatomic) AVCaptionAnimation animation;
@property(nonatomic) AVCaptionTextAlignment textAlignment;
- (void)setTextColor:(CGColorRef)value inRange:(NSRange)range;
- (void)setBackgroundColor:(CGColorRef)value inRange:(NSRange)range;
- (void)setFontWeight:(AVCaptionFontWeight)value inRange:(NSRange)range;
- (void)setFontStyle:(AVCaptionFontStyle)value inRange:(NSRange)range;
- (void)setDecoration:(AVCaptionDecoration)value inRange:(NSRange)range;
- (void)setTextCombine:(AVCaptionTextCombine)value inRange:(NSRange)range;
- (void)setRuby:(AVCaptionRuby *)value inRange:(NSRange)range;
- (void)removeTextColorInRange:(NSRange)range;
- (void)removeBackgroundColorInRange:(NSRange)range;
- (void)removeFontWeightInRange:(NSRange)range;
- (void)removeFontStyleInRange:(NSRange)range;
- (void)removeDecorationInRange:(NSRange)range;
- (void)removeTextCombineInRange:(NSRange)range;
- (void)removeRubyInRange:(NSRange)range;
@end

@interface AVCaptionGroup : NSObject
- (instancetype)initWithTimeRange:(CMTimeRange)timeRange;
- (instancetype)initWithCaptions:(NSArray<AVCaption *> *)captions timeRange:(CMTimeRange)timeRange;
@property(readonly,copy) NSArray<AVCaption *> *captions;
@property(readonly) CMTimeRange timeRange;
@end
