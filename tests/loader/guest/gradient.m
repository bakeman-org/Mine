/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
@interface NSGraphicsContext (GradientProbe)
+ (instancetype)mineContextWithPixels:(uint32_t *)pixels width:(NSUInteger)w height:(NSUInteger)h;
@end
int main(void) {
    @autoreleasepool {
        NSGradient *g = [[[NSGradient alloc]
            initWithColorsAndLocations:NSColor.redColor, 0., NSColor.greenColor, .5,
                                       NSColor.blueColor, 1., nil] autorelease];
        CHECK(g.numberOfColorStops == 3 && [g interpolatedColorAtLocation:.5].greenComponent == 1);
        uint32_t *pixels = calloc(99, 4);
        NSGraphicsContext *gc = [NSGraphicsContext mineContextWithPixels:pixels width:11 height:9];
        [NSGraphicsContext setCurrentContext:gc];
        [g drawInRect:NSMakeRect(1, 1, 9, 7) angle:0];
        CHECK(pixels[0] == 0 && pixels[4 * 11 + 5] == 0xff00ff00);
        CHECK(((pixels[4 * 11 + 1] >> 16) & 255) > 220 && (pixels[4 * 11 + 9] & 255) > 220);
        NSGradient *bw =
            [[[NSGradient alloc] initWithStartingColor:NSColor.blackColor
                                           endingColor:NSColor.whiteColor] autorelease];
        NSBezierPath *path = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(1, 0, 9, 9)];
        [bw drawInBezierPath:path relativeCenterPosition:NSMakePoint(.5, 0)];
        CHECK(pixels[4 * 11 + 5] == 0xff000000 && pixels[4 * 11 + 2] > pixels[4 * 11 + 8]);
        CHECK(pixels[0] == 0);
        [NSGraphicsContext setCurrentContext:nil];
    }
    puts("gradient:stops linear path clipping and offset radial fill");
    return 0;
}
