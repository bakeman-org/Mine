/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSFontDescriptor.h>
#import <CoreText/CoreText.h>

@interface NSFontDescriptor (MineCoreText)
- (instancetype)mineInitWithCoreTextDescriptor:(CTFontDescriptorRef)descriptor;
- (CTFontDescriptorRef)mineCoreTextDescriptor;
@end
