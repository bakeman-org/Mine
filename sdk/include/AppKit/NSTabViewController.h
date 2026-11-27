/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSViewController.h>
#import <AppKit/NSTabView.h>
#import <AppKit/NSToolbar.h>

typedef NSInteger NSTabViewControllerTabStyle;
enum { NSTabViewControllerTabStyleSegmentedControlOnTop, NSTabViewControllerTabStyleSegmentedControlOnBottom,
       NSTabViewControllerTabStyleToolbar, NSTabViewControllerTabStyleUnspecified = -1 };
typedef NSUInteger NSViewControllerTransitionOptions;
enum { NSViewControllerTransitionNone=0, NSViewControllerTransitionCrossfade=1,
       NSViewControllerTransitionSlideUp=0x10, NSViewControllerTransitionSlideDown=0x20,
       NSViewControllerTransitionSlideLeft=0x40, NSViewControllerTransitionSlideRight=0x80,
       NSViewControllerTransitionSlideForward=0x100, NSViewControllerTransitionSlideBackward=0x200,
       NSViewControllerTransitionAllowUserInteraction=0x1000 };

@interface NSTabViewController : NSViewController <NSTabViewDelegate,NSToolbarDelegate>
@property(nonatomic, retain) NSTabView *tabView;
@property(nonatomic) NSTabViewControllerTabStyle tabStyle;
@property(nonatomic) NSViewControllerTransitionOptions transitionOptions;
@property(nonatomic) BOOL canPropagateSelectedChildViewControllerTitle;
@property(nonatomic, copy) NSArray<NSTabViewItem *> *tabViewItems;
@property(nonatomic) NSInteger selectedTabViewItemIndex;
@property(nonatomic, readonly, copy) NSArray<NSViewController *> *childViewControllers;
- (NSTabViewItem *)tabViewItemForViewController:(NSViewController *)controller;
- (void)addTabViewItem:(NSTabViewItem *)item;
- (void)insertTabViewItem:(NSTabViewItem *)item atIndex:(NSInteger)index;
- (void)removeTabViewItem:(NSTabViewItem *)item;
- (void)addChildViewController:(NSViewController *)controller;
- (void)insertChildViewController:(NSViewController *)controller atIndex:(NSInteger)index;
- (void)removeChildViewControllerAtIndex:(NSInteger)index;
@end
