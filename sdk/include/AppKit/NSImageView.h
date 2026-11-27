/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSControl.h>
#import <AppKit/NSImage.h>
typedef NSUInteger NSImageAlignment;
enum { NSImageAlignCenter, NSImageAlignTop, NSImageAlignTopLeft, NSImageAlignTopRight,
       NSImageAlignLeft, NSImageAlignBottom, NSImageAlignBottomLeft, NSImageAlignBottomRight,
       NSImageAlignRight };
@interface NSImageCell : NSCell
@property NSImageScaling imageScaling;
@property NSImageAlignment imageAlignment;
@end
@interface NSImageView : NSControl
@property(retain) NSImage *image;
@property NSImageScaling imageScaling;
@property NSImageAlignment imageAlignment;
@end
