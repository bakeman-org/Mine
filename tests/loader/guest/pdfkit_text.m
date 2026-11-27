/* SPDX-License-Identifier: MIT */
#include "cocoa_check.h"
#import <PDFKit/PDFKit.h>
#import <mine/document_text.h>

int main(int argc, char **argv) {
    CHECK(argc == 2);
    @autoreleasepool {
        NSURL *url = [NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[1]]];
        PDFDocument *document = [[PDFDocument alloc] initWithURL:url];
        CHECK(document.pageCount == 3);
        NSString *last = @"Crème Café SecondPageToken24";
        CHECK([document.string isEqualToString:[@"First page\n\n" stringByAppendingString:last]]);
        PDFPage *first = [document pageAtIndex:0];
        CHECK([first.string isEqualToString:@"First page"] && first.numberOfCharacters == 10);
        PDFPage *blank = [document pageAtIndex:1];
        CHECK(blank && !blank.string && blank.numberOfCharacters == 0);
        PDFPage *held = [[document pageAtIndex:2] retain];
        CHECK([held.string isEqualToString:last] && held.numberOfCharacters == last.length);
        CHECK([document.string hasSuffix:last]);
        [document release];
        CHECK(!held.document && [held.string isEqualToString:last]);
        [held release];

        NSData *bytes = [NSData dataWithContentsOfURL:url];
        int source = mine_pdf_source(bytes.bytes, bytes.length);
        CHECK(source >= 0);
        CHECK(!mine_pdf_read_text(source, -1, 4));
        CHECK(!mine_pdf_read_text(source, 3, 1024));
        mine_pdf_close(source);
    }
    puts("PDFKit extracted page and document text with Unicode, blank pages and bounded reads");
    return 0;
}
