/* SPDX-License-Identifier: MIT -- read-only PDFKit over Mine's isolated PDF helper. */
#import <PDFKit/PDFKit.h>
#include <math.h>
#import <mine/document_text.h>
#import <objc/runtime.h>
#include <stdlib.h>
#include <string.h>

// Existing Mine AppKit helper copies the premultiplied pixels into an NSImage.
@interface NSImage (MinePDFPixels)
+ (instancetype)mineImageWithPremultipliedPixels:(const uint32_t *)pixels
                                           width:(NSUInteger)width
                                          height:(NSUInteger)height;
@end
@interface MinePDFBacking : NSObject {
  @public
    int handle;
    NSData *bytes;
    struct mine_pdf_info first;
    NSMutableDictionary<NSNumber *, NSString *> *text;
}
- (instancetype)initWithData:(NSData *)data;
- (NSString *)textAtIndex:(int)index;
@end
@implementation MinePDFBacking
- (instancetype)initWithData:(NSData *)data {
    if (!(self = [super init]))
        return nil;
    handle = -1;
    if (![data isKindOfClass:NSData.class] || !data.length || data.length > MINE_PDF_MAX_BYTES) {
        [self release];
        return nil;
    }
    bytes = [data copy];
    handle = mine_pdf_open(bytes.bytes, bytes.length, &first);
    if (handle < 0 || first.pages <= 0) {
        [self release];
        return nil;
    }
    return self;
}
- (void)dealloc {
    if (handle >= 0)
        mine_pdf_close(handle);
    [bytes release];
    [text release];
    [super dealloc];
}
- (NSString *)textAtIndex:(int)index {
    @synchronized(self) {
        NSNumber *key = @(index);
        NSString *cached = text[key];
        if (!cached) {
            NSData *output = mine_pdf_read_text(handle, index, MINE_PDF_MAX_TEXT_BYTES);
            if (!output) return nil;
            cached = output.length ? [[[NSString alloc] initWithData:output encoding:NSUTF8StringEncoding] autorelease] : @"";
            if (cached) {
                if (!text) text = [NSMutableDictionary new];
                text[key] = cached;
            }
        }
        return cached.length ? cached : nil;
    }
}
@end

@interface PDFPage (MinePDFPage)
- (instancetype)mineInitWithBacking:(MinePDFBacking *)backing
                           document:(PDFDocument *)document
                              index:(NSUInteger)index;
@end
@implementation PDFDocument
- (instancetype)init {
    if ((self = [super init]))
        _pages = [NSMutableDictionary new];
    return self;
}
- (instancetype)initWithData:(NSData *)data {
    if (!(self = [self init]))
        return nil;
    _backing = [[MinePDFBacking alloc] initWithData:data];
    if (!_backing) {
        [self release];
        return nil;
    }
    return self;
}
- (instancetype)initWithURL:(NSURL *)url {
    if (![url isKindOfClass:NSURL.class] || !url.isFileURL) {
        [self release];
        return nil;
    }
    NSData *data = [NSData dataWithContentsOfURL:url];
    if ((self = [self initWithData:data]))
        _documentURL = [url copy];
    return self;
}
- (void)dealloc {
    // Pages retain the backing, not this document. Clear every cached page's
    // non-owning document reference before releasing the document's cache.
    for (PDFPage *page in _pages.allValues)
        objc_storeWeak((id *)&page->_document, nil);
    [_pages release];
    [_backing release];
    [_documentURL release];
    [super dealloc];
}
- (NSURL *)documentURL {
    return _documentURL;
}

- (Class)pageClass {
    return PDFPage.class;
}
- (NSUInteger)pageCount {
    MinePDFBacking *b = _backing;
    return b ? (NSUInteger)b->first.pages : 0;
}
- (PDFPage *)pageAtIndex:(NSUInteger)index {
    if (index >= self.pageCount)
        return nil;
    @synchronized(self) {
        NSNumber *key = @(index);
        PDFPage *page = _pages[key];
        if (!page) {
            page = [[[self.pageClass alloc] mineInitWithBacking:_backing document:self
                                                          index:index] autorelease];
            if (page)
                _pages[key] = page;
        }
        return page;
    }
}
- (NSUInteger)indexForPage:(PDFPage *)page {
    if (![page isKindOfClass:PDFPage.class] || page->_document != self ||
        page->_index >= self.pageCount) {
        return NSNotFound;
    }
    return page->_index;
}
- (NSData *)dataRepresentation {
    MinePDFBacking *b = _backing;
    return b ? [[b->bytes copy] autorelease] : nil;
}
- (NSString *)string {
    return [(MinePDFBacking *)_backing textAtIndex:-1];
}
@end

@implementation PDFPage
- (instancetype)mineInitWithBacking:(MinePDFBacking *)backing
                           document:(PDFDocument *)document
                              index:(NSUInteger)index {
    if (!(self = [super init]))
        return nil;
    struct mine_pdf_info info;
    if (!backing || index >= (NSUInteger)backing->first.pages) {
        [self release];
        return nil;
    }
    if (!index)
        info = backing->first;
    else if (mine_pdf_info_for_page(backing->handle, (int)index, &info)) {
        [self release];
        return nil;
    }
    for (unsigned b = 0; b < 5; b++)
        for (unsigned n = 0; n < 4; n++)
            if (!isfinite(info.boxes[b][n])) {
                [self release];
                return nil;
            }
    _backing = [backing retain];
    objc_storeWeak((id *)&_document, document);
    _index = index;
    _rotation = info.rotation;
    memcpy(_boxes, info.boxes, sizeof(_boxes));
    return self;
}
- (void)dealloc {
    objc_storeWeak((id *)&_document, nil);
    [_backing release];
    [super dealloc];
}
- (PDFDocument *)document {
    return objc_loadWeak((id *)&_document);
}
- (NSInteger)rotation {
    return _rotation;
}
- (NSString *)string {
    return [(MinePDFBacking *)_backing textAtIndex:(int)_index];
}
- (NSUInteger)numberOfCharacters {
    return self.string.length;
}
- (NSRect)boundsForBox:(PDFDisplayBox)box {
    if (!_backing || box < kPDFDisplayBoxMediaBox || box > kPDFDisplayBoxArtBox)
        return NSZeroRect;
    const double *v = _boxes[box];
    return NSMakeRect(v[0], v[1], v[2], v[3]);
}
- (NSImage *)thumbnailOfSize:(NSSize)size forBox:(PDFDisplayBox)box {
    if (!_backing || (box < kPDFDisplayBoxMediaBox || box > kPDFDisplayBoxArtBox) ||
        !isfinite(size.width) || !isfinite(size.height) || size.width <= 0 || size.height <= 0 ||
        size.width > MINE_PDF_MAX_SIDE || size.height > MINE_PDF_MAX_SIDE)
        return nil;
    double w = _boxes[box][2], h = _boxes[box][3];
    if (_rotation % 180) {
        double t = w;
        w = h;
        h = t;
    }
    if (!(w > 0 && h > 0))
        return nil;
    double scale = fmin(size.width / w, size.height / h);
    int width = (int)fmax(1, floor(w * scale)), height = (int)fmax(1, floor(h * scale));
    if ((int64_t)width * height > MINE_PDF_MAX_PIXELS)
        return nil;
    uint32_t *pixels = calloc((size_t)width * height, sizeof(*pixels));
    if (!pixels)
        return nil;
    MinePDFBacking *b = _backing;
    NSImage *image = nil;
    if (!mine_pdf_raster_box(b->handle, (int)_index, (int)box, width, height, pixels))
        image = [NSImage mineImageWithPremultipliedPixels:pixels
                                                    width:(NSUInteger)width
                                                   height:(NSUInteger)height];
    free(pixels);
    return image;
}
@end
