/* SPDX-License-Identifier: MIT -- public measurements from the owned native oracle. */
#import <AppKit/AppKit.h>
#include <stdio.h>
#include <stdlib.h>
#define CHECK(x) do { if (!(x)) { fprintf(stderr,"slider-metrics:%d:%s\n",__LINE__,#x); abort(); } } while (0)
int main(void) { @autoreleasepool {
    [NSApplication sharedApplication];
    const CGFloat plain[] = {15,13,12,15};
    const CGFloat horizontalTicks[] = {21,18,15,21};
    const CGFloat verticalTicks[] = {22,18,15,22};
    NSUInteger groups=0;
    for (NSUInteger size=0; size<4; ++size)
        for (NSUInteger vertical=0; vertical<2; ++vertical)
            for (NSUInteger ticks=0; ticks<2; ++ticks) {
                NSSlider *slider=[[NSSlider alloc] initWithFrame:NSMakeRect(0,0,vertical?46:134,vertical?134:46)];
                slider.controlSize=size;
                slider.vertical=vertical;
                slider.numberOfTickMarks=ticks?9:0;
                CGFloat thickness=ticks?(vertical?verticalTicks[size]:horizontalTicks[size]):plain[size];
                NSSize expected=vertical?NSMakeSize(thickness,NSViewNoIntrinsicMetric):NSMakeSize(NSViewNoIntrinsicMetric,thickness);
                CHECK(NSEqualSizes(slider.intrinsicContentSize,expected));
                CHECK(slider.isFlipped);
                CHECK(slider.isVertical==(BOOL)vertical);
                ++groups; [slider release];
            }
    CHECK(groups==16);
    puts("slider-metrics:16 native size orientation tick groups preserve natural thickness and unconstrained travel");
    return 0;
} }
