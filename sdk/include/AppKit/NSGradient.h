/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSColor.h>
@class NSBezierPath;
@interface NSGradient : NSObject <NSCopying>
- (instancetype)initWithStartingColor:(NSColor *)start endingColor:(NSColor *)end;
- (instancetype)initWithColors:(NSArray<NSColor *> *)colors;
- (instancetype)initWithColorsAndLocations:(NSColor *)first, ...;
@property(readonly) NSInteger numberOfColorStops;
- (NSColor *)interpolatedColorAtLocation:(CGFloat)location;
- (void)drawInRect:(NSRect)rect angle:(CGFloat)angle;
- (void)drawInBezierPath:(NSBezierPath *)path angle:(CGFloat)angle;
- (void)drawInRect:(NSRect)rect relativeCenterPosition:(NSPoint)position;
- (void)drawInBezierPath:(NSBezierPath *)path relativeCenterPosition:(NSPoint)position;
@end
