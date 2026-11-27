/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSImageRep.h>
#import <AppKit/NSWindow.h>

@interface NSCachedImageRep : NSImageRep
- (instancetype)initWithSize:(NSSize)size depth:(NSWindowDepth)depth separate:(BOOL)separate alpha:(BOOL)alpha;
- (instancetype)initWithWindow:(NSWindow *)window rect:(NSRect)rect;
@property(readonly, retain) NSWindow *window;
@property(readonly) NSRect rect;
@property(readonly) NSInteger bitsPerSample;
@property(readonly) BOOL hasAlpha;
- (BOOL)draw;
@end
