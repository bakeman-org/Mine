/* SPDX-License-Identifier: MIT */
#import "AppKitPrivate.h"
@implementation NSImageCell
- (instancetype)initWithCoder:(NSCoder *)c {
    if ((self = [super initWithCoder:c])) {
        self.image = [self.objectValue isKindOfClass:NSImage.class] ? self.objectValue : nil;
        self.imageScaling = [c decodeIntegerForKey:@"NSScale"];
        self.imageAlignment = [c decodeIntegerForKey:@"NSAlign"];
    }
    return self;
}
- (void)drawInteriorWithFrame:(NSRect)rect inView:(NSView *)view {
    NSImage *image = self.image;
    NSSize size = image.size;
    if (!(size.width > 0 && size.height > 0) || NSIsEmptyRect(rect))
        return;
    if (_imageScaling == NSImageScaleAxesIndependently)
        size = rect.size;
    else if (_imageScaling != NSImageScaleNone) {
        CGFloat sx = rect.size.width / size.width, sy = rect.size.height / size.height;
        CGFloat factor = sx < sy ? sx : sy;
        if (factor < 1 || _imageScaling == NSImageScaleProportionallyUpOrDown) {
            size.width *= factor;
            size.height *= factor;
        }
    }
    NSPoint p = NSMakePoint(NSMidX(rect) - size.width / 2, NSMidY(rect) - size.height / 2);
    switch (_imageAlignment) {
    case NSImageAlignLeft:
    case NSImageAlignTopLeft:
    case NSImageAlignBottomLeft:
        p.x = NSMinX(rect);
        break;
    case NSImageAlignRight:
    case NSImageAlignTopRight:
    case NSImageAlignBottomRight:
        p.x = NSMaxX(rect) - size.width;
        break;
    }
    BOOL top = (_imageAlignment == NSImageAlignTop || _imageAlignment == NSImageAlignTopLeft ||
                _imageAlignment == NSImageAlignTopRight);
    BOOL bottom =
        (_imageAlignment == NSImageAlignBottom || _imageAlignment == NSImageAlignBottomLeft ||
         _imageAlignment == NSImageAlignBottomRight);
    if (top || bottom)
        p.y = (top != view.isFlipped) ? NSMaxY(rect) - size.height : NSMinY(rect);
    [NSGraphicsContext saveGraphicsState];
    @try {
        NSRectClip(rect);
        [image drawInRect:(NSRect){p, size}];
    } @finally {
        [NSGraphicsContext restoreGraphicsState];
    }
}
- (id)copyWithZone:(NSZone *)zone {
    NSImageCell *copy = [super copyWithZone:zone];
    copy.imageAlignment = self.imageAlignment;
    copy.imageScaling = self.imageScaling;
    return copy;
}
@end
@implementation NSImageView
+ (void)initialize {
    if (self == NSImageView.class)
        [self setCellClass:NSImageCell.class];
}
- (NSImage *)image {
    return self.cell.image;
}
- (void)setImage:(NSImage *)image {
    self.cell.image = image;
    self.needsDisplay = YES;
}
- (NSImageAlignment)imageAlignment {
    return [(NSImageCell *)self.cell imageAlignment];
}
- (void)setImageAlignment:(NSImageAlignment)v {
    [(NSImageCell *)self.cell setImageAlignment:v];
    self.needsDisplay = YES;
}
- (NSImageScaling)imageScaling {
    return [(NSImageCell *)self.cell imageScaling];
}
- (void)setImageScaling:(NSImageScaling)v {
    [(NSImageCell *)self.cell setImageScaling:v];
    self.needsDisplay = YES;
}
@end
