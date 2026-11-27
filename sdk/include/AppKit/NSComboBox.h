/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSTextField.h>
@class NSComboBox, NSComboBoxCell;
FOUNDATION_EXPORT NSNotificationName const NSComboBoxWillPopUpNotification,
    NSComboBoxWillDismissNotification, NSComboBoxSelectionIsChangingNotification,
    NSComboBoxSelectionDidChangeNotification;
@protocol NSComboBoxDataSource <NSObject>
@optional
- (NSInteger)numberOfItemsInComboBox:(NSComboBox *)comboBox;
- (id)comboBox:(NSComboBox *)comboBox objectValueForItemAtIndex:(NSInteger)index;
- (NSUInteger)comboBox:(NSComboBox *)comboBox indexOfItemWithStringValue:(NSString *)string;
- (NSString *)comboBox:(NSComboBox *)comboBox completedString:(NSString *)string;
@end
@protocol NSComboBoxCellDataSource <NSObject>
@optional
- (NSInteger)numberOfItemsInComboBoxCell:(NSComboBoxCell *)cell;
- (id)comboBoxCell:(NSComboBoxCell *)cell objectValueForItemAtIndex:(NSInteger)index;
- (NSUInteger)comboBoxCell:(NSComboBoxCell *)cell indexOfItemWithStringValue:(NSString *)string;
- (NSString *)comboBoxCell:(NSComboBoxCell *)cell completedString:(NSString *)string;
@end
@protocol NSComboBoxDelegate <NSTextFieldDelegate>
@optional
- (void)comboBoxWillPopUp:(NSNotification *)notification;
- (void)comboBoxWillDismiss:(NSNotification *)notification;
- (void)comboBoxSelectionIsChanging:(NSNotification *)notification;
- (void)comboBoxSelectionDidChange:(NSNotification *)notification;
@end
#define MINE_COMBO_API \
@property(nonatomic) BOOL hasVerticalScroller, usesDataSource, completes; \
@property(nonatomic) NSSize intercellSpacing; \
@property(nonatomic) CGFloat itemHeight; \
@property(nonatomic) NSInteger numberOfVisibleItems; \
@property(nonatomic, assign) id dataSource; \
@property(readonly) NSInteger numberOfItems, indexOfSelectedItem; \
@property(readonly, copy) NSArray *objectValues; \
@property(readonly, retain) id objectValueOfSelectedItem; \
- (void)addItemWithObjectValue:(id)value; \
- (void)addItemsWithObjectValues:(NSArray *)values; \
- (void)insertItemWithObjectValue:(id)value atIndex:(NSInteger)index; \
- (void)removeItemWithObjectValue:(id)value; \
- (void)removeItemAtIndex:(NSInteger)index; \
- (void)removeAllItems; \
- (id)itemObjectValueAtIndex:(NSInteger)index; \
- (NSInteger)indexOfItemWithObjectValue:(id)value; \
- (void)selectItemAtIndex:(NSInteger)index; \
- (void)selectItemWithObjectValue:(id)value; \
- (void)deselectItemAtIndex:(NSInteger)index; \
- (void)reloadData; \
- (void)noteNumberOfItemsChanged; \
- (void)scrollItemAtIndexToTop:(NSInteger)index; \
- (void)scrollItemAtIndexToVisible:(NSInteger)index; \
- (NSString *)completedString:(NSString *)string;
@interface NSComboBoxCell : NSTextFieldCell
MINE_COMBO_API
@end
@interface NSComboBox : NSTextField
MINE_COMBO_API
@end
#undef MINE_COMBO_API
