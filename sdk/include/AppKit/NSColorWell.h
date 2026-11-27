/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSControl.h>
@class NSColor, NSImage;
typedef NSInteger NSColorWellStyle;
enum { NSColorWellStyleDefault, NSColorWellStyleMinimal, NSColorWellStyleExpanded };

@interface NSColorWell : NSControl
+ (instancetype)colorWellWithStyle:(NSColorWellStyle)style;
@property(nonatomic, retain) NSColor *color;
@property(nonatomic, retain) NSImage *image;
@property(nonatomic, getter=isBordered) BOOL bordered;
@property(nonatomic, getter=isActive, readonly) BOOL active;
@property(nonatomic) BOOL supportsAlpha;
@property(nonatomic) NSColorWellStyle colorWellStyle;
@property(nonatomic) SEL pulldownAction;
- (void)activate:(BOOL)exclusive;
- (void)deactivate;
- (void)takeColorFrom:(id)sender;
- (void)drawWellInside:(NSRect)rect;
@end
