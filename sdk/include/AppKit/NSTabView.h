/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSView.h>
#import <AppKit/NSControl.h>
@class NSFont, NSTabView, NSTabViewItem, NSViewController, NSImage;
typedef NSUInteger NSTabViewType, NSTabState;
enum {
    NSTopTabsBezelBorder,
    NSLeftTabsBezelBorder,
    NSBottomTabsBezelBorder,
    NSRightTabsBezelBorder,
    NSNoTabsBezelBorder,
    NSNoTabsLineBorder,
    NSNoTabsNoBorder
};
enum { NSSelectedTab, NSBackgroundTab, NSPressedTab };
@protocol NSTabViewDelegate <NSObject>
@optional
- (BOOL)tabView:(NSTabView *)tabs shouldSelectTabViewItem:(NSTabViewItem *)item;
- (void)tabView:(NSTabView *)tabs willSelectTabViewItem:(NSTabViewItem *)item;
- (void)tabView:(NSTabView *)tabs didSelectTabViewItem:(NSTabViewItem *)item;
- (void)tabViewDidChangeNumberOfTabViewItems:(NSTabView *)tabs;
@end
@interface NSTabViewItem : NSObject
- (instancetype)initWithIdentifier:(id)identifier;
+ (instancetype)tabViewItemWithViewController:(NSViewController *)controller;
@property(nonatomic, retain) NSViewController *viewController;
@property(nonatomic, retain) NSImage *image;
@property(nonatomic, copy) NSString *toolTip;
@property(nonatomic, retain) id identifier;
@property(nonatomic, copy) NSString *label;
@property(nonatomic, retain) NSView *view;
@property(nonatomic, assign) NSView *initialFirstResponder;
@property(readonly, assign) NSTabView *tabView;
@property(readonly) NSTabState tabState;
@end
@interface NSTabView : NSView
@property(nonatomic, assign) id<NSTabViewDelegate> delegate;
@property(nonatomic, retain) NSFont *font;
@property(nonatomic) NSTabViewType tabViewType;
@property(nonatomic) NSControlSize controlSize;
@property(nonatomic) BOOL drawsBackground, allowsTruncatedLabels;
@property(readonly, copy) NSArray<NSTabViewItem *> *tabViewItems;
@property(readonly) NSInteger numberOfTabViewItems;
@property(readonly, assign) NSTabViewItem *selectedTabViewItem;
@property(readonly) NSRect contentRect;
- (void)addTabViewItem:(NSTabViewItem *)item;
- (void)insertTabViewItem:(NSTabViewItem *)item atIndex:(NSInteger)index;
- (void)removeTabViewItem:(NSTabViewItem *)item;
- (NSTabViewItem *)tabViewItemAtIndex:(NSInteger)i;
- (NSInteger)indexOfTabViewItem:(NSTabViewItem *)item;
- (NSInteger)indexOfTabViewItemWithIdentifier:(id)identifier;
- (NSTabViewItem *)tabViewItemAtPoint:(NSPoint)point;
- (void)selectTabViewItem:(NSTabViewItem *)item;
- (void)selectTabViewItemAtIndex:(NSInteger)index;
- (void)selectTabViewItemWithIdentifier:(id)identifier;
- (void)takeSelectedTabViewItemFromSender:(id)sender;
- (void)selectFirstTabViewItem:(id)sender;
- (void)selectLastTabViewItem:(id)sender;
- (void)selectNextTabViewItem:(id)sender;
- (void)selectPreviousTabViewItem:(id)sender;
@end
