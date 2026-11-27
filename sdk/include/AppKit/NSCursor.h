/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSObjCRuntime.h>
#import <Foundation/NSGeometry.h>
@class NSImage;
@interface NSCursor : NSObject
- (instancetype)initWithImage:(NSImage *)image hotSpot:(NSPoint)hotSpot;
@property(readonly, retain) NSImage *image;
@property(readonly) NSPoint hotSpot;
+ (NSCursor *)arrowCursor;
+ (NSCursor *)pointingHandCursor;
+ (NSCursor *)IBeamCursor;
+ (NSCursor *)crosshairCursor;
+ (NSCursor *)openHandCursor;
+ (NSCursor *)closedHandCursor;
+ (NSCursor *)dragCopyCursor;
+ (NSCursor *)dragLinkCursor;
+ (NSCursor *)operationNotAllowedCursor;
+ (NSCursor *)resizeLeftRightCursor;
+ (NSCursor *)resizeUpDownCursor;
+ (NSCursor *)currentCursor;
+ (void)setHiddenUntilMouseMoves:(BOOL)hidden;
- (void)set;
@end
