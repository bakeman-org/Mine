/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSButton.h>
#import <AppKit/NSMenu.h>
@class NSStatusItem;
#define NSVariableStatusItemLength ((CGFloat)-1)
#define NSSquareStatusItemLength ((CGFloat)-2)
@interface NSStatusBar : NSObject
+ (NSStatusBar *)systemStatusBar;
@property(readonly) CGFloat thickness;
- (NSStatusItem *)statusItemWithLength:(CGFloat)length;
- (void)removeStatusItem:(NSStatusItem *)item;
@end
@interface NSStatusBarButton : NSButton
@end
@interface NSStatusItem : NSObject
@property(readonly, weak) NSStatusBar *statusBar;
@property(readonly, retain) NSStatusBarButton *button;
@property(nonatomic) CGFloat length;
@property(nonatomic,retain) NSMenu *menu;
@property(nonatomic,retain) NSImage *image;
@property(nonatomic,copy) NSString *title, *toolTip, *autosaveName;
@property(nonatomic) NSUInteger behavior;
@property(nonatomic) BOOL highlightMode;
@property(nonatomic,getter=isEnabled) BOOL enabled;
@property(nonatomic,getter=isVisible) BOOL visible;
@property(nonatomic,assign) id target;
@property(nonatomic) SEL action;
@end
