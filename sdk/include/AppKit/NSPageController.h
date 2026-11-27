/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSViewController.h>

typedef NSString *NSPageControllerObjectIdentifier;
typedef NSInteger NSPageControllerTransitionStyle;
enum { NSPageControllerTransitionStyleStackHistory, NSPageControllerTransitionStyleStackBook,
       NSPageControllerTransitionStyleHorizontalStrip };
@class NSPageController;
@protocol NSPageControllerDelegate <NSObject>
@optional
- (NSPageControllerObjectIdentifier)pageController:(NSPageController *)controller identifierForObject:(id)object;
- (NSViewController *)pageController:(NSPageController *)controller viewControllerForIdentifier:(NSPageControllerObjectIdentifier)identifier;
- (NSRect)pageController:(NSPageController *)controller frameForObject:(id)object;
- (void)pageController:(NSPageController *)controller prepareViewController:(NSViewController *)child withObject:(id)object;
- (void)pageController:(NSPageController *)controller didTransitionToObject:(id)object;
- (void)pageControllerWillStartLiveTransition:(NSPageController *)controller;
- (void)pageControllerDidEndLiveTransition:(NSPageController *)controller;
@end

@interface NSPageController : NSViewController
@property(nonatomic, weak) id<NSPageControllerDelegate> delegate;
@property(nonatomic, copy) NSArray *arrangedObjects;
@property(nonatomic) NSInteger selectedIndex;
@property(nonatomic, readonly) NSViewController *selectedViewController;
@property(nonatomic) NSPageControllerTransitionStyle transitionStyle;
- (void)navigateBack:(id)sender;
- (void)navigateForward:(id)sender;
- (void)navigateForwardToObject:(id)object;
- (void)takeSelectedIndexFrom:(id)sender;
- (void)completeTransition;
- (instancetype)animator;
@end
