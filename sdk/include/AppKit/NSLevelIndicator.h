/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSSlider.h>
@class NSColor,NSImage;
typedef NSUInteger NSLevelIndicatorStyle;
enum { NSLevelIndicatorStyleRelevancy,NSLevelIndicatorStyleContinuousCapacity,
       NSLevelIndicatorStyleDiscreteCapacity,NSLevelIndicatorStyleRating };
typedef NSUInteger NSLevelIndicatorPlaceholderVisibility;
enum { NSLevelIndicatorPlaceholderVisibilityAutomatic,NSLevelIndicatorPlaceholderVisibilityAlways,
       NSLevelIndicatorPlaceholderVisibilityWhileEditing };
@interface NSLevelIndicatorCell : NSActionCell
- (instancetype)initWithLevelIndicatorStyle:(NSLevelIndicatorStyle)style;
@property(nonatomic) NSLevelIndicatorStyle levelIndicatorStyle;
@property(nonatomic) double minValue,maxValue,warningValue,criticalValue;
@property(nonatomic) NSInteger numberOfTickMarks,numberOfMajorTickMarks;
@property(nonatomic) NSTickMarkPosition tickMarkPosition;
- (NSRect)rectOfTickMarkAtIndex:(NSInteger)index;
- (double)tickMarkValueAtIndex:(NSInteger)index;
@end
@interface NSLevelIndicator : NSControl
@property(nonatomic) NSLevelIndicatorStyle levelIndicatorStyle;
@property(nonatomic) double minValue,maxValue,warningValue,criticalValue;
@property(nonatomic) NSInteger numberOfTickMarks,numberOfMajorTickMarks;
@property(nonatomic) NSTickMarkPosition tickMarkPosition;
@property(nonatomic,getter=isEditable) BOOL editable;
@property(nonatomic) BOOL drawsTieredCapacityLevels;
@property(nonatomic,retain) NSColor *fillColor,*warningFillColor,*criticalFillColor;
@property(nonatomic,retain) NSImage *ratingImage,*ratingPlaceholderImage;
@property(nonatomic) NSLevelIndicatorPlaceholderVisibility placeholderVisibility;
- (NSRect)rectOfTickMarkAtIndex:(NSInteger)index;
- (double)tickMarkValueAtIndex:(NSInteger)index;
@end
