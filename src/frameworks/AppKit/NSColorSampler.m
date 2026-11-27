/* SPDX-License-Identifier: MIT */
#import <AppKit/NSColorSampler.h>
#include <dispatch/dispatch.h>
#include <mine/display_abi.h>

@implementation NSColorSampler
- (void)showSamplerWithSelectionHandler:(void (^)(NSColor *))selectionHandler {
    if (!selectionHandler) return;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        double rgb[3] = {0};
        const BOOL selected = mine_pick_screen_color(rgb) == 0;
        const double red = rgb[0], green = rgb[1], blue = rgb[2];
        dispatch_async(dispatch_get_main_queue(), ^{
            selectionHandler(selected ? [NSColor colorWithSRGBRed:red green:green blue:blue alpha:1] : nil);
        });
    });
}
@end
