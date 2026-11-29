/* SPDX-License-Identifier: MIT -- public Quick Look panel ABI subset. */
#pragma once
#import <AppKit/NSWindow.h>

@class QLPreviewPanel;

@protocol QLPreviewItem <NSObject>
@optional
- (NSURL *)previewItemURL;
- (NSString *)previewItemTitle;
@end

@protocol QLPreviewPanelDataSource <NSObject>
- (NSInteger)numberOfPreviewItemsInPreviewPanel:(QLPreviewPanel *)panel;
- (id<QLPreviewItem>)previewPanel:(QLPreviewPanel *)panel previewItemAtIndex:(NSInteger)index;
@end

@protocol QLPreviewPanelDelegate <NSObject>
@optional
- (BOOL)previewPanel:(QLPreviewPanel *)panel handleEvent:(NSEvent *)event;
- (NSRect)previewPanel:(QLPreviewPanel *)panel sourceFrameOnScreenForPreviewItem:(id<QLPreviewItem>)item;
- (NSImage *)previewPanel:(QLPreviewPanel *)panel transitionImageForPreviewItem:(id<QLPreviewItem>)item contentRect:(NSRect *)contentRect;
- (void)beginPreviewPanelControl:(QLPreviewPanel *)panel;
- (void)endPreviewPanelControl:(QLPreviewPanel *)panel;
@end

@interface QLPreviewPanel : NSWindow
+ (QLPreviewPanel *)sharedPreviewPanel;
+ (QLPreviewPanel *)sharedPreviewPanelIfExists;
@property(nonatomic, assign) id<QLPreviewPanelDataSource> dataSource;
@property(nonatomic, assign) id<QLPreviewPanelDelegate> delegate;
@property(nonatomic, assign) id currentController;
@property(readonly) BOOL isVisible;
- (void)reloadData;
- (void)updateController;
- (void)setPositionNearPreviewItem:(id<QLPreviewItem>)item;
@end
