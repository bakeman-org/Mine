/* SPDX-License-Identifier: MIT */
#include <mine/font_abi.h>
extern uint64_t mine_host_font_open(const char *, double, int, int, struct mine_font_info *);
extern void mine_host_font_close(uint64_t);
extern int32_t mine_host_font_shape(uint64_t, const uint16_t *, uint32_t, struct mine_glyph *,
                                    uint32_t, double *);
extern int mine_host_font_draw(uint64_t, const struct mine_glyph *, uint32_t,
                               const struct mine_text_target *);
uint64_t mine_font_open(const char *name, double points, int bold, int fallback,
                        struct mine_font_info *info) {
    return mine_host_font_open(name, points, bold, fallback, info);
}
void mine_font_close(uint64_t handle) {
    mine_host_font_close(handle);
}
int32_t mine_font_shape(uint64_t h, const uint16_t *s, uint32_t n, struct mine_glyph *g,
                        uint32_t cap, double *w) {
    return mine_host_font_shape(h, s, n, g, cap, w);
}
int mine_font_draw(uint64_t h, const struct mine_glyph *g, uint32_t n,
                   const struct mine_text_target *target) {
    return mine_host_font_draw(h, g, n, target);
}

extern uint64_t mine_host_font_open_traits(const char *, double, unsigned, struct mine_font_info *);
extern unsigned mine_host_font_traits(uint64_t);
extern int mine_host_font_families(char *, uint32_t);
uint64_t mine_font_open_traits(const char *family, double size, unsigned traits, struct mine_font_info *info) {
    return mine_host_font_open_traits(family, size, traits, info);
}
unsigned mine_font_traits(uint64_t handle) { return mine_host_font_traits(handle); }
int mine_font_families(char *names, uint32_t capacity) { return mine_host_font_families(names, capacity); }

extern uint64_t mine_host_font_open_weight(const char *, double, double, struct mine_font_info *);
uint64_t mine_font_open_weight(const char *family, double size, double weight, struct mine_font_info *info) {
    return mine_host_font_open_weight(family, size, weight, info);
}

extern uint64_t mine_host_font_open_ui(const char *, double, double, struct mine_font_info *);
uint64_t mine_font_open_ui(const char *language, double size, double weight, struct mine_font_info *info) {
    return mine_host_font_open_ui(language, size, weight, info);
}
