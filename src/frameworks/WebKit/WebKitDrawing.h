/* SPDX-License-Identifier: MIT */
#pragma once
#import "../AppKit/MineCanvas.h"
#import <WebKit/WKWebView.h>
@class NSImage;
__attribute__((visibility("hidden")))
void mineWebDrawPixels(NSGraphicsContext *context, NSRect bounds, NSRect dirty,
                       const uint32_t *pixels, NSUInteger width, NSUInteger height,
                       NSImage **cachedImage);

@interface WKWebView (MineLegacyWebView)
- (void)mineSetLegacyOptions:(uint32_t)options;
- (void)mineResetLegacySnapshot;
- (BOOL)mineDrawSnapshotInContext:(NSGraphicsContext *)context bounds:(NSRect)bounds dirty:(NSRect)dirty;
- (void)insertText:(id)text;
- (void)copy:(id)sender;
- (void)cut:(id)sender;
- (void)paste:(id)sender;
- (void)selectAll:(id)sender;
- (void)undo:(id)sender;
- (void)redo:(id)sender;
@end
