/* SPDX-License-Identifier: MIT -- private Mine PDF renderer protocol. */
#pragma once
#include <stddef.h>
#include <stdint.h>
enum {
    MINE_PDF_MAX_SIDE = 16384,
    MINE_PDF_MAX_PIXELS = 32 * 1024 * 1024,
    MINE_PDF_MAX_BYTES = 256 * 1024 * 1024,
    MINE_PDF_MAX_TEXT_BYTES = 32 * 1024 * 1024
};
struct mine_pdf_info {
    double boxes[5][4];
    int32_t rotation, pages;
};
#ifdef __cplusplus
extern "C" {
#endif
int mine_pdf_open(const void *bytes, size_t length, struct mine_pdf_info *first);
int mine_pdf_source(const void *bytes, size_t length);
int mine_pdf_info_for_page(int handle, int index, struct mine_pdf_info *info);
int mine_pdf_raster(int handle, int index, int width, int height, uint32_t *pixels);
int mine_pdf_raster_box(int handle, int index, int box, int width, int height, uint32_t *pixels);
/* On success, returns an owned descriptor for UTF-8 text. Index -1 reads all pages. */
int mine_pdf_text(int handle, int index, size_t limit, size_t *length);
void mine_pdf_close(int handle);
#ifdef __cplusplus
}
#endif
