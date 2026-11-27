/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSGeometry.h>

/* Pure spring/strut geometry, shared by actual NSView autoresizing and the
 * scroll tiler's prediction. Predicting a viewport must not invoke setters. */
static inline CGFloat mineAutoresizingPositive(CGFloat n) { return 0>n ? 0 : n; }
static inline void mineAutoresizingAxis(CGFloat *origin, CGFloat *extent,
                                        CGFloat before, CGFloat after, unsigned flex) {
    if (!flex || before == after)
        return;
    CGFloat parts[] = {*origin, *extent, before - *origin - *extent};
    CGFloat total = 0;
    int count = 0;
    for (int i = 0; i < 3; i++)
        if (flex & (1u << i)) {
            total += mineAutoresizingPositive(parts[i]);
            count++;
        }
    CGFloat change = after - before;
    if (flex & 1)
        *origin += change * (total > 0 ? mineAutoresizingPositive(parts[0]) / total : 1.0 / count);
    if (flex & 2)
        *extent = mineAutoresizingPositive(*extent + change *
            (total > 0 ? mineAutoresizingPositive(parts[1]) / total : 1.0 / count));
}
static inline NSRect mineAutoresizingFrame(NSRect frame, NSRect parentBounds,
                                            NSSize old, NSUInteger mask) {
    frame.origin.x -= parentBounds.origin.x;
    frame.origin.y -= parentBounds.origin.y;
    mineAutoresizingAxis(&frame.origin.x,&frame.size.width,old.width,parentBounds.size.width,mask & 7);
    mineAutoresizingAxis(&frame.origin.y,&frame.size.height,old.height,parentBounds.size.height,(mask >> 3) & 7);
    frame.origin.x += parentBounds.origin.x;
    frame.origin.y += parentBounds.origin.y;
    return frame;
}
