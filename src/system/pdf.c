/* SPDX-License-Identifier: MIT */
#include <mine/pdf_abi.h>
extern int mine_host_pdf_open(const void *, size_t, struct mine_pdf_info *);
extern int mine_host_pdf_source(const void *, size_t);
extern int mine_host_pdf_info(int, int, struct mine_pdf_info *);
extern int mine_host_pdf_render(int, int, int, int, uint32_t *);
extern int mine_host_pdf_render_box(int, int, int, int, int, uint32_t *);
extern int mine_host_pdf_text(int, int, size_t, size_t *);
extern void mine_host_pdf_close(int);
int mine_pdf_open(const void *bytes, size_t n, struct mine_pdf_info *info) {
    return mine_host_pdf_open(bytes, n, info);
}
int mine_pdf_source(const void *bytes, size_t n) {
    return mine_host_pdf_source(bytes, n);
}
int mine_pdf_info_for_page(int f, int i, struct mine_pdf_info *v) {
    return mine_host_pdf_info(f, i, v);
}
int mine_pdf_raster(int f, int i, int w, int h, uint32_t *v) {
    return mine_host_pdf_render(f, i, w, h, v);
}
int mine_pdf_raster_box(int f, int i, int box, int w, int h, uint32_t *v) {
    return mine_host_pdf_render_box(f, i, box, w, h, v);
}
int mine_pdf_text(int f, int i, size_t limit, size_t *length) {
    return mine_host_pdf_text(f, i, limit, length);
}
void mine_pdf_close(int f) {
    mine_host_pdf_close(f);
}
