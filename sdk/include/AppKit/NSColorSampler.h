/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSColor.h>

@interface NSColorSampler : NSObject
- (void)showSamplerWithSelectionHandler:(void (^)(NSColor * _Nullable selectedColor))selectionHandler;
@end
