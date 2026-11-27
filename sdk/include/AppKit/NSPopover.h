/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSViewController.h>
#import <AppKit/NSAppearance.h>
#import <Foundation/NSGeometry.h>
typedef NSInteger NSPopoverBehavior;
enum { NSPopoverBehaviorApplicationDefined=0,NSPopoverBehaviorTransient=1,NSPopoverBehaviorSemitransient=2 };
@class NSPopover;
@protocol NSPopoverDelegate <NSObject>
@optional
- (BOOL)popoverShouldClose:(NSPopover *)popover;
- (void)popoverWillShow:(NSNotification *)notification;
- (void)popoverDidShow:(NSNotification *)notification;
- (void)popoverWillClose:(NSNotification *)notification;
- (void)popoverDidClose:(NSNotification *)notification;
@end
FOUNDATION_EXPORT NSNotificationName const NSPopoverWillShowNotification,NSPopoverDidShowNotification,
    NSPopoverWillCloseNotification,NSPopoverDidCloseNotification;
@interface NSPopover : NSResponder <NSCoding,NSAppearanceCustomization>
@property(nonatomic,weak) id<NSPopoverDelegate> delegate;
@property(nonatomic,retain) NSViewController *contentViewController;
@property(nonatomic) NSSize contentSize;
@property(nonatomic) NSPopoverBehavior behavior;
@property(nonatomic) BOOL animates;
@property(nonatomic,readonly,getter=isShown) BOOL shown;
@property(nonatomic) NSRect positioningRect;
@property(nonatomic,readonly,getter=isDetached) BOOL detached;
- (void)showRelativeToRect:(NSRect)rect ofView:(NSView *)view preferredEdge:(NSRectEdge)edge __attribute__((swift_name("show(relativeTo:of:preferredEdge:)")));
- (void)performClose:(id)sender;
- (void)close;
@end
