/* SPDX-License-Identifier: MIT -- independently authored read-only PDFKit slice. */
#pragma once
#import <AppKit/NSImage.h>
#import <Foundation/Foundation.h>
typedef NSInteger PDFDisplayBox;
enum {
    kPDFDisplayBoxMediaBox = 0,
    kPDFDisplayBoxCropBox = 1,
    kPDFDisplayBoxBleedBox = 2,
    kPDFDisplayBoxTrimBox = 3,
    kPDFDisplayBoxArtBox = 4
};
@class PDFPage;
@interface PDFDocument : NSObject {
  @private
    id _backing;
    NSMutableDictionary *_pages;
    NSURL *_documentURL;
}
- (instancetype)initWithData:(NSData *)data;
- (instancetype)initWithURL:(NSURL *)url;
@property(nonatomic, readonly) NSURL *documentURL;
@property(readonly) NSUInteger pageCount;
@property(readonly) Class pageClass;
@property(nonatomic, readonly, copy) NSString *string;
- (PDFPage *)pageAtIndex:(NSUInteger)index;
- (NSUInteger)indexForPage:(PDFPage *)page;
- (NSData *)dataRepresentation;
@end
@interface PDFPage : NSObject {
  @package
    id _backing;
    PDFDocument *_document;
    NSUInteger _index;
    double _boxes[5][4];
    NSInteger _rotation;
}
@property(readonly) PDFDocument *document;
@property(readonly) NSInteger rotation;
@property(nonatomic, readonly, copy) NSString *string;
@property(nonatomic, readonly) NSUInteger numberOfCharacters;
- (NSRect)boundsForBox:(PDFDisplayBox)box;
- (NSImage *)thumbnailOfSize:(NSSize)size forBox:(PDFDisplayBox)box;
@end
