/* SPDX-License-Identifier: MIT -- classes and APIs Electron references but no
 * Mine feature exercises yet. The classes register with the runtime so class
 * lookups succeed; instances behave as inert objects. */
#import <Foundation/Foundation.h>
#import <AppKit/AppKit.h>
#import "AppKitPrivate.h"

NSString *const NSTextInputReplacementRangeAttributeName = @"NSTextInputReplacementRangeAttributeName";

void NSPerformService(NSString *service, NSPasteboard *pboard) {
    (void)service;
    (void)pboard;
}

@implementation NSNextStepFrame
@end

@implementation NSThemeFrame
@end

@implementation NSColorList
@end

@implementation NSMenuItemBadge
@end

@implementation NSPreviewRepresentingActivityItem
@end

@implementation NSAccessibilityCustomAction
@end

@implementation NSAccessibilityRemoteUIElement
@end

@implementation NSScrubberImageItemView
@end

@implementation NSColorPickerTouchBarItem
@end
