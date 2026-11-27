/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSTitlebarAccessoryViewController.h>
#import <AppKit/NSWindow.h>
@interface NSTitlebarAccessoryViewController (MineTitlebar)
- (NSWindow *)mineAccessoryWindow;
- (void)mineSetAccessoryWindow:(NSWindow *)window;
- (NSView *)mineAccessoryContainer;
- (NSSize)mineAccessoryNaturalSize;
- (void)mineSetAccessoryFrame:(NSRect)frame contentSize:(NSSize)size;
@end
@interface NSWindow (MineTitlebarAccessories)
- (void)mineSetTitlebarAccessoryViewControllers:(NSArray *)controllers;
- (void)mineTitlebarAccessoriesChanged;
- (void)mineRemoveTitlebarAccessory:(NSTitlebarAccessoryViewController *)controller;
- (void)mineLayoutWindowChrome;
- (CGFloat)mineTitlebarAccessoriesHeight;
- (void)mineLayoutTitlebarAccessories;
- (NSRect)mineTitlebarTextFrameWithHeight:(CGFloat)height;
@end
@interface NSViewController (MineTitlebarMetrics)
- (void)mineViewMetricsDidChange:(NSView *)view;
@end
