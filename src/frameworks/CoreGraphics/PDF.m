/* SPDX-License-Identifier: MIT */
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>
#include <mine/pdf_abi.h>
#include <math.h>
#include <stdlib.h>

@interface MineCGPDFStorage : NSObject {
@public
    int handle;
    struct mine_pdf_info first;
}
@end
@implementation MineCGPDFStorage
- (instancetype)init {
    if ((self = [super init])) handle = -1;
    return self;
}
- (void)dealloc {
    if (handle >= 0) mine_pdf_close(handle);
    [super dealloc];
}
@end

@interface MineCGPDFDocument : NSObject {
@public
    MineCGPDFStorage *storage;
    NSMutableDictionary *pages;
}
@end
@implementation MineCGPDFDocument
- (void)dealloc {
    [pages release];
    [storage release];
    [super dealloc];
}
@end

@interface MineCGPDFPage : NSObject {
@public
    MineCGPDFStorage *storage;
    int index;
    struct mine_pdf_info info;
}
@end
@implementation MineCGPDFPage
- (void)dealloc {
    [storage release];
    [super dealloc];
}
@end

static CGPDFDocumentRef openDocument(NSData *data) {
    if (!data.length || data.length > MINE_PDF_MAX_BYTES) return NULL;
    MineCGPDFStorage *storage = [MineCGPDFStorage new];
    storage->handle = mine_pdf_open(data.bytes, data.length, &storage->first);
    if (storage->handle < 0 || storage->first.pages <= 0) {
        [storage release];
        return NULL;
    }
    MineCGPDFDocument *document = [MineCGPDFDocument new];
    document->storage = storage;
    document->pages = [NSMutableDictionary new];
    return (CGPDFDocumentRef)document;
}
CGPDFDocumentRef CGPDFDocumentCreateWithProvider(CGDataProviderRef provider) {
    if (!provider) return NULL;
    NSData *data = (NSData *)CGDataProviderCopyData(provider);
    CGPDFDocumentRef result = openDocument(data);
    [data release];
    return result;
}
CGPDFDocumentRef CGPDFDocumentCreateWithURL(CFURLRef url) {
    NSURL *file = (NSURL *)url;
    if (![file isKindOfClass:NSURL.class] || !file.isFileURL) return NULL;
    NSNumber *size = nil;
    if (![file getResourceValue:&size forKey:NSURLFileSizeKey error:NULL] ||
        size.unsignedLongLongValue > MINE_PDF_MAX_BYTES) return NULL;
    return openDocument([NSData dataWithContentsOfURL:file]);
}
CFTypeID CGPDFDocumentGetTypeID(void) { return (CFTypeID)MineCGPDFDocument.class; }
CFTypeID CGPDFPageGetTypeID(void) { return (CFTypeID)MineCGPDFPage.class; }
size_t CGPDFDocumentGetNumberOfPages(CGPDFDocumentRef reference) {
    MineCGPDFDocument *document = (MineCGPDFDocument *)reference;
    return [document isKindOfClass:MineCGPDFDocument.class] ? document->storage->first.pages : 0;
}
CGPDFPageRef CGPDFDocumentGetPage(CGPDFDocumentRef reference, size_t number) {
    MineCGPDFDocument *document = (MineCGPDFDocument *)reference;
    if (number < 1 || number > CGPDFDocumentGetNumberOfPages(reference)) return NULL;
    @synchronized (document) {
        NSNumber *key = @(number);
        MineCGPDFPage *page = document->pages[key];
        if (!page) {
            struct mine_pdf_info info = document->storage->first;
            if (number != 1 && mine_pdf_info_for_page(document->storage->handle, (int)number-1, &info))
                return NULL;
            page = [MineCGPDFPage new];
            page->storage = [document->storage retain];
            page->index = (int)number-1;
            page->info = info;
            document->pages[key] = page;
            [page release];
        }
        return (CGPDFPageRef)page;
    }
}
CGRect CGPDFPageGetBoxRect(CGPDFPageRef reference, CGPDFBox box) {
    MineCGPDFPage *page = (MineCGPDFPage *)reference;
    if (![page isKindOfClass:MineCGPDFPage.class] || box < kCGPDFMediaBox || box > kCGPDFArtBox)
        return CGRectZero;
    const double *bounds = page->info.boxes[box];
    return CGRectMake(bounds[0], bounds[1], bounds[2], bounds[3]);
}
int CGPDFPageGetRotationAngle(CGPDFPageRef reference) {
    MineCGPDFPage *page = (MineCGPDFPage *)reference;
    return [page isKindOfClass:MineCGPDFPage.class] ? page->info.rotation : 0;
}
static CGAffineTransform pageRotation(int angle) {
    switch (((angle % 360) + 360) % 360) {
        case 90: return CGAffineTransformMake(0,-1,1,0,0,0);
        case 180: return CGAffineTransformMake(-1,0,0,-1,0,0);
        case 270: return CGAffineTransformMake(0,1,-1,0,0,0);
        default: return CGAffineTransformIdentity;
    }
}
CGAffineTransform CGPDFPageGetDrawingTransform(CGPDFPageRef page, CGPDFBox box, CGRect target,
                                               int degrees, bool preserveAspectRatio) {
    CGRect source = CGRectIntersection(CGPDFPageGetBoxRect(page, box), CGPDFPageGetBoxRect(page, kCGPDFMediaBox));
    if (CGRectIsNull(source) || CGRectIsEmpty(source) || CGRectIsEmpty(target) || degrees % 90)
        return CGAffineTransformIdentity;
    CGAffineTransform transform = pageRotation(CGPDFPageGetRotationAngle(page) + degrees % 360);
    CGRect rotated = CGRectApplyAffineTransform(source, transform);
    double sx = target.size.width / rotated.size.width, sy = target.size.height / rotated.size.height;
    if (preserveAspectRatio) sx = sy = fmin(sx, sy);
    double tx = CGRectGetMidX(target) - CGRectGetMidX(rotated)*sx;
    double ty = CGRectGetMidY(target) - CGRectGetMidY(rotated)*sy;
    return CGAffineTransformConcat(transform, CGAffineTransformMake(sx,0,0,sy,tx,ty));
}
static void releasePixels(void *unused, const void *pixels, size_t length) {
    (void)unused;
    (void)length;
    free((void *)pixels);
}
void CGContextDrawPDFPage(CGContextRef context, CGPDFPageRef reference) {
    MineCGPDFPage *page = (MineCGPDFPage *)reference;
    if (!context || ![page isKindOfClass:MineCGPDFPage.class]) return;
    CGRect media = CGPDFPageGetBoxRect(reference, kCGPDFMediaBox);
    if (CGRectIsEmpty(media)) return;
    CGAffineTransform rotation = pageRotation(page->info.rotation);
    CGRect rotated = CGRectApplyAffineTransform(media, rotation);
    CGAffineTransform inverse = CGAffineTransformInvert(rotation);
    CGAffineTransform device = CGAffineTransformConcat(inverse, CGContextGetCTM(context));
    double width = rotated.size.width*hypot(device.a, device.b);
    double height = rotated.size.height*hypot(device.c, device.d);
    if (!(width > 0 && height > 0 && isfinite(width) && isfinite(height))) return;
    double scale = fmin(1, fmin(MINE_PDF_MAX_SIDE / fmax(width,height), sqrt(MINE_PDF_MAX_PIXELS / width / height)));
    int w = (int)fmax(1, floor(width*scale)), h = (int)fmax(1, floor(height*scale));
    size_t bytes = (size_t)w*h*sizeof(uint32_t);
    uint32_t *pixels = malloc(bytes);
    if (!pixels) return;
    if (mine_pdf_raster_box(page->storage->handle, page->index, kCGPDFMediaBox, w, h, pixels)) {
        free(pixels);
        return;
    }
    CGDataProviderRef provider = CGDataProviderCreateWithData(NULL, pixels, bytes, releasePixels);
    if (!provider) { free(pixels); return; }
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGImageRef image = CGImageCreate(w,h,8,32,(size_t)w*4,space,
        kCGBitmapByteOrder32Little | kCGImageAlphaPremultipliedFirst,provider,NULL,true,kCGRenderingIntentDefault);
    CGColorSpaceRelease(space);
    CGDataProviderRelease(provider);
    if (image) {
        CGContextSaveGState(context);
        CGContextConcatCTM(context, inverse);
        CGContextDrawImage(context, rotated, image);
        CGContextRestoreGState(context);
        CGImageRelease(image);
    }
}
