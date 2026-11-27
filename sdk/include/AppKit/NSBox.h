/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSFont.h>
#import <AppKit/NSView.h>
@class NSColor;
typedef NSUInteger NSBoxType, NSTitlePosition, NSBorderType;
enum {
    NSBoxPrimary = 0,
    NSBoxSecondary = 1,
    NSBoxSeparator = 2,
    NSBoxOldStyle = 3,
    NSBoxCustom = 4
};
enum {
    NSNoTitle = 0,
    NSAboveTop = 1,
    NSAtTop = 2,
    NSBelowTop = 3,
    NSAboveBottom = 4,
    NSAtBottom = 5,
    NSBelowBottom = 6
};
enum { NSNoBorder = 0, NSLineBorder = 1, NSBezelBorder = 2, NSGrooveBorder = 3 };
@interface NSBox : NSView
@property(nonatomic) NSBoxType boxType;
@property(nonatomic) NSBorderType borderType;
@property(nonatomic) NSTitlePosition titlePosition;
@property(nonatomic, copy) NSString *title;
@property(nonatomic, retain) NSFont *titleFont;
@property(nonatomic, retain) NSView *contentView;
@property(nonatomic) NSSize contentViewMargins;
@property(nonatomic, retain) NSColor *fillColor, *borderColor;
@property(nonatomic) CGFloat borderWidth, cornerRadius;
@property(nonatomic, getter=isTransparent) BOOL transparent;
@property(readonly) NSRect titleRect, borderRect;
@end
