/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSView.h>
#import <AppKit/NSAppKitConstants.h>
@class NSSharingService, NSImage;
@protocol NSSharingServiceDelegate <NSObject>
@optional
- (void)sharingService:(NSSharingService *)service willShareItems:(NSArray *)items;
- (void)sharingService:(NSSharingService *)service didShareItems:(NSArray *)items;
- (void)sharingService:(NSSharingService *)service didFailToShareItems:(NSArray *)items error:(NSError *)error;
@end
@interface NSSharingService : NSObject
+ (instancetype)sharingServiceNamed:(NSString *)name;
+ (NSArray *)sharingServicesForItems:(NSArray *)items;
@property(readonly,copy) NSString *title, *menuItemTitle;
@property(readonly,retain) NSImage *image;
@property(copy) NSArray<NSString *> *recipients;
@property(copy) NSString *subject;
@property(weak) id<NSSharingServiceDelegate> delegate;
- (BOOL)canPerformWithItems:(NSArray *)items;
- (void)performWithItems:(NSArray *)items;
@end
@class NSSharingServicePicker;
@protocol NSSharingServicePickerDelegate <NSObject>
@optional
- (NSArray *)sharingServicePicker:(NSSharingServicePicker *)picker sharingServicesForItems:(NSArray *)items proposedSharingServices:(NSArray *)services;
- (id<NSSharingServiceDelegate>)sharingServicePicker:(NSSharingServicePicker *)picker delegateForSharingService:(NSSharingService *)service;
- (void)sharingServicePicker:(NSSharingServicePicker *)picker didChooseSharingService:(NSSharingService *)service;
@end
@interface NSSharingServicePicker : NSObject
- (instancetype)initWithItems:(NSArray *)items;
@property(weak) id<NSSharingServicePickerDelegate> delegate;
- (void)showRelativeToRect:(NSRect)rect ofView:(NSView *)view preferredEdge:(NSRectEdge)edge;
@end
