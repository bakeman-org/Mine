/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSPanel.h>

@interface NSColorPanel : NSPanel
+ (NSColorPanel *)sharedColorPanel;
@property (nonatomic, strong) NSColor *color;
@property (nonatomic) CGFloat alpha;
@property (nonatomic) BOOL showsAlpha;
@property (nonatomic) BOOL continuous;
@property (nonatomic, assign) id target;
@property (nonatomic) SEL action;
@end
