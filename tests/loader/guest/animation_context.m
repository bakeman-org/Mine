/* SPDX-License-Identifier: MIT */
#include "cocoa_check.h"
#import <AppKit/AppKit.h>
#import <Foundation/Foundation.h>
@interface NSGraphicsContext (ProbeBitmap)
+ (instancetype)mineContextWithPixels:(uint32_t *)pixels
                                width:(NSUInteger)width
                               height:(NSUInteger)height;
@end
@interface NSView (ProbeTree)
- (void)mineDrawTreeInContext:(NSGraphicsContext *)context;
@end
@interface PaintedView : NSView
@end
@implementation PaintedView
- (void)drawRect:(NSRect)rect {
    [[NSColor redColor] setFill];
    NSRectFill(rect);
}
@end
int main(void) {
    @autoreleasepool {
        PaintedView *v = [[[PaintedView alloc] initWithFrame:NSMakeRect(0, 0, 4, 4)] autorelease];
        NSLayoutConstraint *c = [v.widthAnchor constraintEqualToConstant:4];
        __block int done = 0;
        [NSAnimationContext
            runAnimationGroup:^(NSAnimationContext *ctx) {
              ctx.duration = .06;
              [NSAnimationContext beginGrouping];
              CHECK(NSAnimationContext.currentContext.duration == .06);
              c.animator.constant = 24;
              [NSAnimationContext endGrouping];
              CHECK(ctx == NSAnimationContext.currentContext);
            }
            completionHandler:^{
              ++done;
            }];
        CHECK(done == 0);
        NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:2];
        while (!done && limit.timeIntervalSinceNow > 0)
            [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:limit];
        CHECK(done == 1 && c.constant == 24);
        [NSAnimationContext
            runAnimationGroup:^(NSAnimationContext *ctx) {
              ctx.duration = 3;
              v.animator.alphaValue = 0;
            }
            completionHandler:^{
              ++done;
            }];
        [NSAnimationContext
            runAnimationGroup:^(NSAnimationContext *ctx) {
              ctx.duration = 0;
              v.animator.alphaValue = .5;
            }
            completionHandler:^{
              ++done;
            }];
        CHECK(done == 3 && v.alphaValue == .5);
        uint32_t *pixels = calloc(16, sizeof(*pixels));
        NSGraphicsContext *gc = [NSGraphicsContext mineContextWithPixels:pixels width:4 height:4];
        [NSGraphicsContext setCurrentContext:gc];
        [v mineDrawTreeInContext:gc];
        CHECK(pixels[5] == 0x80800000);
        [NSGraphicsContext setCurrentContext:nil];
    }
    puts("animation:group timing replacement and opacity");
    return 0;
}
