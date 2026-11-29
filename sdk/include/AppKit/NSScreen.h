/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSWindow.h>
@class NSColorSpace;
@interface NSScreen : NSObject
+ (NSArray<NSScreen *> *)screens;
+ (NSScreen *)mainScreen;
+ (NSScreen *)deepestScreen;
@property(readonly) NSRect frame, visibleFrame;
@property(readonly) CGFloat backingScaleFactor;
@property(readonly) NSInteger maximumFramesPerSecond;
@property(readonly) NSTimeInterval minimumRefreshInterval, maximumRefreshInterval;
@property(readonly) NSWindowDepth depth;
@property(readonly) const NSWindowDepth *supportedWindowDepths;
@property(readonly, retain) NSColorSpace *colorSpace;
@property(readonly) CGFloat maximumExtendedDynamicRangeColorComponentValue;
@property(readonly) CGFloat maximumPotentialExtendedDynamicRangeColorComponentValue;
@property(readonly) CGFloat maximumReferenceExtendedDynamicRangeColorComponentValue;
@property(readonly, copy) NSDictionary *deviceDescription;
@property(readonly, copy) NSString *localizedName;
@property(readonly) NSEdgeInsets safeAreaInsets;
@end
