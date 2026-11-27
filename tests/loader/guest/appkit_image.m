/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
#include <stdint.h>
#include <string.h>
@interface NSGraphicsContext (ImageProbe)
+ (instancetype)mineContextWithPixels:(uint32_t *)pixels width:(NSUInteger)w height:(NSUInteger)h;
@end
@interface NSGraphicsContext (PixelProbe)
+ (instancetype)mineContextWithPixels:(uint32_t *)pixels
                                width:(NSUInteger)width
                               height:(NSUInteger)height;
- (void)mineSetView:(NSView *)view;
@end
@interface NSImage (PixelProbe)
+ (instancetype)mineImageWithPremultipliedPixels:(const uint32_t *)pixels
                                           width:(NSUInteger)width
                                          height:(NSUInteger)height;
@end
@interface PixelFlippedView : NSView
@end
@implementation PixelFlippedView
- (BOOL)isFlipped {
    return YES;
}
@end

static const uint32_t background = 0xff0000ff;
static NSGraphicsContext *canvas(uint32_t **pixels) {
    *pixels = calloc(36, sizeof(**pixels));
    CHECK(*pixels);
    for (unsigned i = 0; i < 36; ++i)
        (*pixels)[i] = background;
    NSGraphicsContext *context = [NSGraphicsContext mineContextWithPixels:*pixels width:6 height:6];
    [NSGraphicsContext setCurrentContext:context];
    return context;
}
static void expectBlock(const uint32_t *pixels, unsigned left, unsigned top, unsigned width,
                        unsigned height, const uint32_t *expected) {
    for (unsigned row = 0; row < 6; ++row)
        for (unsigned column = 0; column < 6; ++column) {
            uint32_t wanted =
                row >= top && row < top + height && column >= left && column < left + width
                    ? expected[(row - top) * width + column - left]
                    : background;
            if (pixels[row * 6 + column] != wanted) {
                fprintf(stderr, "image-pixel-copy:(%u,%u) got %08x expected %08x\n", column, row,
                        pixels[row * 6 + column], wanted);
                abort();
            }
        }
}
static void draw(NSImage *image, NSCompositingOperation operation, BOOL respect) {
    [image drawInRect:NSMakeRect(1, 1, 2, 2)
              fromRect:NSZeroRect
             operation:operation
              fraction:1
        respectFlipped:respect
                 hints:nil];
}
static void pixelCopy(void) {
    // Top-down input: red / half-alpha green, then blue / transparent.
    const uint32_t samples[] = {0xffff0000, 0x80008000, 0xff0000ff, 0};
    NSImage *image = [NSImage mineImageWithPremultipliedPixels:samples width:2 height:2];
    CHECK(image);
    const uint32_t over[] = {0xffff0000, 0xff00807f, 0xff0000ff, 0xff0000ff};
    const uint32_t reverse[] = {0xff0000ff, 0xff0000ff, 0xffff0000, 0xff00807f};
    const uint32_t clear[] = {0, 0, 0, 0};
    uint32_t *pixels;
    canvas(&pixels);
    draw(image, NSCompositeSourceOver, YES);
    expectBlock(pixels, 1, 3, 2, 2, over);
    canvas(&pixels);
    draw(image, NSCompositeCopy, YES);
    expectBlock(pixels, 1, 3, 2, 2, samples);
    canvas(&pixels);
    draw(image, NSCompositeClear, YES);
    expectBlock(pixels, 1, 3, 2, 2, clear);

    // A 2x backing bitmap still copies its individual pixels at device scale 1:1.
    canvas(&pixels);
    image.size = NSMakeSize(1, 1);
    NSAffineTransform *scale = [NSAffineTransform transform];
    [scale scaleBy:2];
    [scale concat];
    [image drawInRect:NSMakeRect(1, 1, 1, 1)];
    expectBlock(pixels, 2, 2, 2, 2, over);
    image.size = NSMakeSize(2, 2);

    canvas(&pixels);
    NSAffineTransform *flip = [NSAffineTransform transform];
    [flip translateXBy:0 yBy:6];
    [flip scaleXBy:1 yBy:-1];
    [flip concat];
    draw(image, NSCompositeSourceOver, YES);
    expectBlock(pixels, 1, 1, 2, 2, reverse);
    PixelFlippedView *view =
        [[[PixelFlippedView alloc] initWithFrame:NSMakeRect(0, 0, 6, 6)] autorelease];
    NSGraphicsContext *context = canvas(&pixels);
    [context mineSetView:view];
    draw(image, NSCompositeSourceOver, YES);
    expectBlock(pixels, 1, 1, 2, 2, over);
    context = canvas(&pixels);
    [context mineSetView:view];
    draw(image, NSCompositeSourceOver, NO);
    expectBlock(pixels, 1, 1, 2, 2, reverse);

    canvas(&pixels);
    NSRectClip(NSMakeRect(2, 1, 1, 2));
    draw(image, NSCompositeSourceOver, YES);
    const uint32_t clipped[] = {0xff0000ff, 0xff00807f, 0xff0000ff, 0xff0000ff};
    expectBlock(pixels, 1, 3, 2, 2, clipped);
    canvas(&pixels);
    [[NSBezierPath bezierPathWithRect:NSMakeRect(2, 1, 1, 2)] addClip];
    draw(image, NSCompositeSourceOver, YES);
    expectBlock(pixels, 1, 3, 2, 2, clipped);
    canvas(&pixels);
    [image drawInRect:NSMakeRect(1, 1, 2, 2)
             fromRect:NSZeroRect
            operation:NSCompositeSourceOver
             fraction:.5];
    const uint32_t faded[] = {0xff80007f, 0xff0040bf, 0xff0000ff, 0xff0000ff};
    expectBlock(pixels, 1, 3, 2, 2, faded);
    const uint32_t opaque[] = {0xffff0000, 0xff00ff00, 0xff0000ff, 0xffffffff};
    NSImage *solid = [NSImage mineImageWithPremultipliedPixels:opaque width:2 height:2];
    canvas(&pixels);
    draw(solid, NSCompositeSourceOver, YES);
    expectBlock(pixels, 1, 3, 2, 2, opaque);
    canvas(&pixels);
    [solid drawInRect:NSMakeRect(-1, 5, 2, 2)];
    const uint32_t white[] = {0xffffffff};
    expectBlock(pixels, 0, 0, 1, 1, white);
}
static void backingReduction(void) {
    // Four independently specified 2x2 blocks average to the four expected pixels below.
    // The translucent block has alphas 128,0,64,0 and premultiplied greens 128,0,64,0.
    const uint32_t samples[] = {
        0xffff0000, 0xff000000, 0x80008000, 0, 0xff000000, 0xffff0000, 0x40004000, 0,
        0xff0000ff, 0xff0000ff, 0,          0, 0xff00ff00, 0xff00ff00, 0,          0};
    const uint32_t copied[] = {0xff800000, 0x30003000, 0xff008080, 0};
    const uint32_t over[] = {0xff800000, 0xff0030cf, 0xff008080, 0xff0000ff};
    const uint32_t reversed[] = {0xff008080, 0xff0000ff, 0xff800000, 0xff0030cf};
    const uint32_t clear[] = {0, 0, 0, 0};
    NSImage *image = [NSImage mineImageWithPremultipliedPixels:samples width:4 height:4];
    image.size = NSMakeSize(2, 2);
    uint32_t *pixels;
    canvas(&pixels);
    draw(image, NSCompositeCopy, YES);
    expectBlock(pixels, 1, 3, 2, 2, copied);
    canvas(&pixels);
    draw(image, NSCompositeSourceOver, YES);
    expectBlock(pixels, 1, 3, 2, 2, over);
    canvas(&pixels);
    draw(image, NSCompositeClear, YES);
    expectBlock(pixels, 1, 3, 2, 2, clear);
    canvas(&pixels);
    NSRectClip(NSMakeRect(2, 1, 1, 2));
    draw(image, NSCompositeSourceOver, YES);
    const uint32_t clipped[] = {0xff0000ff, 0xff0030cf, 0xff0000ff, 0xff0000ff};
    expectBlock(pixels, 1, 3, 2, 2, clipped);
    canvas(&pixels);
    NSAffineTransform *flip = [NSAffineTransform transform];
    [flip translateXBy:0 yBy:6];
    [flip scaleXBy:1 yBy:-1];
    [flip concat];
    draw(image, NSCompositeSourceOver, YES);
    expectBlock(pixels, 1, 1, 2, 2, reversed);
    PixelFlippedView *view =
        [[[PixelFlippedView alloc] initWithFrame:NSMakeRect(0, 0, 6, 6)] autorelease];
    NSGraphicsContext *context = canvas(&pixels);
    [context mineSetView:view];
    draw(image, NSCompositeSourceOver, YES);
    expectBlock(pixels, 1, 1, 2, 2, over);
}

static uint32_t referencedPixel(NSImage *image) {
    uint32_t *pixels=calloc(1,4);
    NSGraphicsContext *context=[NSGraphicsContext mineContextWithPixels:pixels width:1 height:1];
    [NSGraphicsContext saveGraphicsState];
    @try {
        [NSGraphicsContext setCurrentContext:context];
        [image drawInRect:NSMakeRect(0,0,1,1) fromRect:NSZeroRect operation:NSCompositeCopy fraction:1];
    } @finally { [NSGraphicsContext restoreGraphicsState]; }
    return pixels[0];
}
static void referencedFiles(const uint8_t *png,NSUInteger length) {
    NSFileManager *manager=NSFileManager.defaultManager;
    NSString *directory=[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    CHECK([manager createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:NULL]);
    NSString *path=[directory stringByAppendingPathComponent:@"created-later.png"];
    NSImage *image=[[[NSImage alloc] initByReferencingFile:path] autorelease];
    NSImage *copy=[[image copy] autorelease];
    CHECK(image && copy && ![manager fileExistsAtPath:path]);
    CHECK([[NSData dataWithBytes:png length:length] writeToFile:path atomically:NO]);
    CHECK(image.valid && copy.valid && image.representations.count>0);
    CHECK(NSEqualSizes(image.size,NSMakeSize(1,1)) && referencedPixel(image)==0x80283c50);
    CHECK([manager removeItemAtPath:path error:NULL]);
    CHECK(referencedPixel(image)==0x80283c50 && referencedPixel(copy)==0x80283c50);
    const uint32_t blue=0xff0000ff;
    NSImage *replacement=[NSImage mineImageWithPremultipliedPixels:&blue width:1 height:1];
    CHECK([replacement.TIFFRepresentation writeToFile:path atomically:NO]);
    [image recache];
    CHECK(image.valid && referencedPixel(image)==blue && referencedPixel(copy)==0x80283c50);
    NSString *cwd=manager.currentDirectoryPath;
    CHECK([manager changeCurrentDirectoryPath:directory]);
    NSImage *relative=[[[NSImage alloc] initByReferencingFile:@"relative.png"] autorelease];
    relative.size=NSMakeSize(3,2);
    CHECK([manager changeCurrentDirectoryPath:cwd]);
    CHECK([[NSData dataWithBytes:png length:length] writeToFile:[directory stringByAppendingPathComponent:@"relative.png"] atomically:NO]);
    CHECK(relative.valid && NSEqualSizes(relative.size,NSMakeSize(3,2)) && referencedPixel(relative)==0x80283c50);
    NSString *badPath=[directory stringByAppendingPathComponent:@"invalid.png"];
    CHECK([[NSData dataWithBytes:png length:5] writeToFile:badPath atomically:NO]);
    NSImage *bad=[[[NSImage alloc] initByReferencingFile:badPath] autorelease];
    bad.size=NSMakeSize(1,1);
    CHECK(bad && !bad.valid && ![bad CGImageForProposedRect:NULL context:nil hints:nil]);
    CHECK([[NSData dataWithBytes:png length:length] writeToFile:badPath atomically:NO]);
    [bad recache];CHECK(bad.valid && referencedPixel(bad)==0x80283c50);
    CHECK([manager removeItemAtPath:directory error:NULL]);
}
int main(int argc, char **argv) {
    @autoreleasepool {
        pixelCopy();
        backingReduction();
        [NSGraphicsContext setCurrentContext:nil];
        NSImage *pattern = [NSImage imageWithSize:NSMakeSize(2, 2)
                                          flipped:NO
                                   drawingHandler:^BOOL(NSRect rect) {
                                     [[NSColor redColor] setFill];
                                     NSRectFill(NSMakeRect(0, 1, 2, 1));
                                     [[NSColor blueColor] setFill];
                                     NSRectFill(NSMakeRect(0, 0, 2, 1));
                                     return YES;
                                   }];
        CHECK(pattern && pattern.valid);
        NSImage *copy = [[pattern copy] autorelease];
        [copy lockFocus];
        [[NSColor greenColor] setFill];
        NSRectFill(NSMakeRect(0, 1, 1, 1));
        [copy unlockFocus];
        CHECK(!NSGraphicsContext.currentContext);
        uint32_t *out = calloc(36, 4);
        NSGraphicsContext *ctx = [NSGraphicsContext mineContextWithPixels:out width:6 height:6];
        [NSGraphicsContext setCurrentContext:ctx];
        // One RGBA pixel. Check straight-to-premultiplied conversion and malformed input.
        static const uint8_t png[] = {
            0x89, 0x50, 0x4e, 0x47, 0xd,  0xa,  0x1a, 0xa,  0x0,  0x0,  0x0,  0xd,  0x49, 0x48,
            0x44, 0x52, 0x0,  0x0,  0x0,  0x1,  0x0,  0x0,  0x0,  0x1,  0x8,  0x6,  0x0,  0x0,
            0x0,  0x1f, 0x15, 0xc4, 0x89, 0x0,  0x0,  0x0,  0xd,  0x49, 0x44, 0x41, 0x54, 0x78,
            0x9c, 0x63, 0x8,  0xa8, 0x58, 0xd0, 0x0,  0x0,  0x4,  0x6d, 0x1,  0xe9, 0x6c, 0xe8,
            0xf1, 0x38, 0x0,  0x0,  0x0,  0x0,  0x49, 0x45, 0x4e, 0x44, 0xae, 0x42, 0x60, 0x82};
        NSImage *decoded =
            [[[NSImage alloc] initWithData:[NSData dataWithBytes:png
                                                          length:sizeof(png)]] autorelease];
        CHECK(decoded && NSEqualSizes(decoded.size, NSMakeSize(1, 1)));
        [decoded drawInRect:NSMakeRect(0, 5, 1, 1)];
        CHECK(out[0] == 0x80283c50);
        CHECK(![[NSImage alloc] initWithData:[NSData dataWithBytes:png length:5]]);
        referencedFiles(png,sizeof(png));
        [copy drawInRect:NSMakeRect(5, 5, 1, 1)];
        CHECK(out[5] == 0xff404080);
        [pattern drawInRect:NSMakeRect(1, 1, 2, 2)];
        CHECK(out[3 * 6 + 1] == 0xffff0000 && out[4 * 6 + 1] == 0xff0000ff);
        NSImageView *view =
            [[[NSImageView alloc] initWithFrame:NSMakeRect(0, 0, 2, 2)] autorelease];
        view.image = copy;
        [view.cell drawWithFrame:NSMakeRect(3, 1, 2, 2) inView:view];
        CHECK(out[3 * 6 + 3] == 0xff00ff00 && out[3 * 6 + 4] == 0xffff0000);
        [copy drawInRect:NSMakeRect(0, 0, 1, 1)
                fromRect:NSMakeRect(0, 1, 1, 1)
               operation:NSCompositeSourceOver
                fraction:.5];
        CHECK(out[30] == 0x80008000);
        [NSGraphicsContext setCurrentContext:nil];
        if (argc == 3) {
            NSImage *image = [NSImage imageNamed:[NSString stringWithUTF8String:argv[1]]];
            CHECK(image && image == [NSImage imageNamed:[NSString stringWithUTF8String:argv[1]]]);
            int w = image.size.width, h = image.size.height;
            CHECK(w > 0 && h > 0 && (size_t)w * h < 10000000);
            uint32_t *pixels = calloc((size_t)w * h, 4);
            [NSGraphicsContext setCurrentContext:[NSGraphicsContext mineContextWithPixels:pixels
                                                                                    width:w
                                                                                   height:h]];
            [image drawInRect:NSMakeRect(0, 0, w, h)];
            FILE *f = fopen(argv[2], "wb");
            CHECK(f && fwrite(pixels, 4, (size_t)w * h, f) == (size_t)w * h && !fclose(f));
            printf("%dx%d\n", w, h);
            [NSGraphicsContext setCurrentContext:nil];
        }
    }
    puts("image:focus drawing independence crop and image view");
    return 0;
}
