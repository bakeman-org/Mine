/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSPanel.h>
@class NSFont;
@interface NSFontPanel : NSPanel
+ (NSFontPanel *)sharedFontPanel;
+ (BOOL)sharedFontPanelExists;
- (void)setPanelFont:(NSFont *)font isMultiple:(BOOL)multiple;
- (NSFont *)panelConvertFont:(NSFont *)font;
@end
