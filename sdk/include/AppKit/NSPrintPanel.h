/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSPrintOperation.h>
@class NSViewController;
typedef NSUInteger NSPrintPanelOptions;
enum { NSPrintPanelShowsCopies=1, NSPrintPanelShowsPageRange=2, NSPrintPanelShowsPaperSize=4,
       NSPrintPanelShowsOrientation=8, NSPrintPanelShowsScaling=16, NSPrintPanelShowsPrintSelection=32,
       NSPrintPanelShowsPageSetupAccessory=1u<<8, NSPrintPanelShowsPreview=1u<<17 };
@interface NSPrintPanel : NSObject
+ (NSPrintPanel *)printPanel;
@property NSPrintPanelOptions options;
@property(readonly,retain) NSPrintInfo *printInfo;
@property(copy) NSString *defaultButtonTitle, *helpAnchor, *jobStyleHint;
@property(readonly, copy) NSArray *accessoryControllers;
- (void)addAccessoryController:(NSViewController *)controller;
- (void)removeAccessoryController:(NSViewController *)controller;
- (NSModalResponse)runModal;
- (NSModalResponse)runModalWithPrintInfo:(NSPrintInfo *)info;
- (void)beginSheetWithPrintInfo:(NSPrintInfo *)info modalForWindow:(NSWindow *)window delegate:(id)delegate
                 didEndSelector:(SEL)selector contextInfo:(void *)context;
@end
