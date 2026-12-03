/* SPDX-License-Identifier: MIT -- embedded Quick Look preview view. */
#pragma once
#import <AppKit/NSView.h>

@protocol QLPreviewItem;

typedef NSInteger QLPreviewDisplayState;
enum {
    QLPreviewDisplayStateNone = 0,
    QLPreviewDisplayStateLoading = 1,
    QLPreviewDisplayStateReady = 2
};

@interface QLPreviewView : NSView
@property(nonatomic, readonly) QLPreviewDisplayState displayState;
@property(nonatomic, assign) id<QLPreviewItem> previewItem;
- (void)refreshPreviewItem;
@end
