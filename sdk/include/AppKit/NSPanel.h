/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSWindow.h>
@interface NSPanel : NSWindow
@property BOOL becomesKeyOnlyIfNeeded;
@property BOOL worksWhenModal;
@property(getter=isFloatingPanel) BOOL floatingPanel;
@end
