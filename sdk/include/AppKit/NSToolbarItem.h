/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>
@class NSImage, NSView, NSToolbar, NSToolbarItem;
typedef NSString *NSToolbarItemIdentifier;
FOUNDATION_EXPORT NSToolbarItemIdentifier const NSToolbarSpaceItemIdentifier;
FOUNDATION_EXPORT NSToolbarItemIdentifier const NSToolbarFlexibleSpaceItemIdentifier;
@protocol NSToolbarItemValidation <NSObject>
- (BOOL)validateToolbarItem:(NSToolbarItem *)item;
@end
@interface NSToolbarItem : NSObject <NSCopying>
- (instancetype)initWithItemIdentifier:(NSToolbarItemIdentifier)identifier;
@property(readonly,copy) NSToolbarItemIdentifier itemIdentifier;
@property(readonly,assign) NSToolbar *toolbar;
@property(nonatomic,copy) NSString *label, *paletteLabel, *toolTip;
@property(nonatomic,retain) NSImage *image;
@property(nonatomic,retain) NSView *view;
@property(assign) id target;
@property(nonatomic) SEL action;
@property NSInteger tag;
@property(nonatomic,getter=isEnabled) BOOL enabled;
@property BOOL autovalidates;
@property(nonatomic) NSSize minSize, maxSize;
- (void)validate;
@end
