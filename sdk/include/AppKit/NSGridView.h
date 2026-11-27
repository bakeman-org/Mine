/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSLayoutConstraint.h>
@class NSGridView, NSGridRow, NSGridColumn;
typedef NSInteger NSGridCellPlacement, NSGridRowAlignment;
enum { NSGridCellPlacementInherited, NSGridCellPlacementNone, NSGridCellPlacementLeading,
    NSGridCellPlacementTop = NSGridCellPlacementLeading, NSGridCellPlacementTrailing,
    NSGridCellPlacementBottom = NSGridCellPlacementTrailing, NSGridCellPlacementCenter, NSGridCellPlacementFill };
enum { NSGridRowAlignmentInherited, NSGridRowAlignmentNone, NSGridRowAlignmentFirstBaseline, NSGridRowAlignmentLastBaseline };
FOUNDATION_EXPORT const CGFloat NSGridViewSizeForContent;

@interface NSGridCell : NSObject
+ (NSView *)emptyContentView;
@property(nonatomic, retain) NSView *contentView;
@property(nonatomic, readonly, assign) NSGridRow *row;
@property(nonatomic, readonly, assign) NSGridColumn *column;
@property(nonatomic) NSGridCellPlacement xPlacement, yPlacement;
@property(nonatomic) NSGridRowAlignment rowAlignment;
@property(nonatomic, copy) NSArray<NSLayoutConstraint *> *customPlacementConstraints;
@end
@interface NSGridRow : NSObject
@property(nonatomic, readonly, assign) NSGridView *gridView;
@property(readonly) NSInteger numberOfCells;
@property(nonatomic) CGFloat height, topPadding, bottomPadding;
@property(nonatomic, getter=isHidden) BOOL hidden;
@property(nonatomic) NSGridCellPlacement yPlacement;
@property(nonatomic) NSGridRowAlignment rowAlignment;
- (NSGridCell *)cellAtIndex:(NSInteger)index;
- (void)mergeCellsInRange:(NSRange)range;
@end
@interface NSGridColumn : NSObject
@property(nonatomic, readonly, assign) NSGridView *gridView;
@property(readonly) NSInteger numberOfCells;
@property(nonatomic) CGFloat width, leadingPadding, trailingPadding;
@property(nonatomic, getter=isHidden) BOOL hidden;
@property(nonatomic) NSGridCellPlacement xPlacement;
- (NSGridCell *)cellAtIndex:(NSInteger)index;
- (void)mergeCellsInRange:(NSRange)range;
@end
@interface NSGridView : NSView
+ (instancetype)gridViewWithViews:(NSArray<NSArray<NSView *> *> *)rows;
+ (instancetype)gridViewWithNumberOfColumns:(NSInteger)columns rows:(NSInteger)rows;
@property(readonly) NSInteger numberOfRows, numberOfColumns;
@property(nonatomic) CGFloat rowSpacing, columnSpacing;
@property(nonatomic) NSGridCellPlacement xPlacement, yPlacement;
@property(nonatomic) NSGridRowAlignment rowAlignment;
- (NSGridRow *)rowAtIndex:(NSInteger)index;
- (NSGridColumn *)columnAtIndex:(NSInteger)index;
- (NSInteger)indexOfRow:(NSGridRow *)row;
- (NSInteger)indexOfColumn:(NSGridColumn *)column;
- (NSGridCell *)cellAtColumnIndex:(NSInteger)column rowIndex:(NSInteger)row;
- (NSGridCell *)cellForView:(NSView *)view;
- (NSGridRow *)addRowWithViews:(NSArray<NSView *> *)views;
- (NSGridRow *)insertRowAtIndex:(NSInteger)index withViews:(NSArray<NSView *> *)views;
- (void)removeRowAtIndex:(NSInteger)index;
- (void)moveRowAtIndex:(NSInteger)from toIndex:(NSInteger)to;
- (NSGridColumn *)addColumnWithViews:(NSArray<NSView *> *)views;
- (NSGridColumn *)insertColumnAtIndex:(NSInteger)index withViews:(NSArray<NSView *> *)views;
- (void)removeColumnAtIndex:(NSInteger)index;
- (void)moveColumnAtIndex:(NSInteger)from toIndex:(NSInteger)to;
- (void)mergeCellsInHorizontalRange:(NSRange)columns verticalRange:(NSRange)rows;
@end
