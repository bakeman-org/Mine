/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSGeometry.h>
#import <AppKit/NSImage.h>
@class NSString;
typedef NSString *NSDeviceDescriptionKey;
typedef NSUInteger NSFocusRingPlacement;
enum { NSFocusRingOnly=0,NSFocusRingBelow=1,NSFocusRingAbove=2 };
FOUNDATION_EXPORT void NSSetFocusRingStyle(NSFocusRingPlacement placement);
FOUNDATION_EXPORT NSDeviceDescriptionKey const NSDeviceSize;
FOUNDATION_EXPORT NSDeviceDescriptionKey const NSDeviceIsScreen;
FOUNDATION_EXPORT void NSDrawThreePartImage(NSRect frame, NSImage *startCap, NSImage *centerFill, NSImage *endCap, BOOL vertical, NSCompositingOperation operation, CGFloat fraction, BOOL flipped);
FOUNDATION_EXPORT void NSDrawNinePartImage(NSRect frame, NSImage *topLeft, NSImage *top, NSImage *topRight, NSImage *left, NSImage *center, NSImage *right, NSImage *bottomLeft, NSImage *bottom, NSImage *bottomRight, NSCompositingOperation operation, CGFloat fraction, BOOL flipped);
FOUNDATION_EXPORT void NSRectFill(NSRect rect);
FOUNDATION_EXPORT void NSRectFillUsingOperation(NSRect rect, NSCompositingOperation operation);
FOUNDATION_EXPORT void NSFrameRect(NSRect rect);
FOUNDATION_EXPORT void NSFrameRectWithWidth(NSRect rect, CGFloat width);
FOUNDATION_EXPORT void NSFrameRectWithWidthUsingOperation(NSRect rect,CGFloat width,NSCompositingOperation operation);
FOUNDATION_EXPORT void NSRectClip(NSRect rect);
FOUNDATION_EXPORT void NSRectFillList(const NSRect *rects, NSInteger count);
FOUNDATION_EXPORT void NSRectFillListUsingOperation(const NSRect *rects, NSInteger count, NSCompositingOperation operation);
FOUNDATION_EXPORT void NSDisableScreenUpdates(void);
FOUNDATION_EXPORT void NSEnableScreenUpdates(void);
