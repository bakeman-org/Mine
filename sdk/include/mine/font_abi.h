/* SPDX-License-Identifier: MIT -- immutable font handles and caller-owned buffers. */
#pragma once
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
struct mine_font_info {
    char family[192], name[192];
    double ascent, descent, leading, underlinePosition, underlineThickness;
    uint32_t glyphCount;
};
struct mine_glyph {
    /* A glyph index belongs to one face. Slots are owned by the base font
     * handle, remain valid until it is closed, and never change meaning. */
    uint32_t glyph, cluster, font_slot, reserved;
    double xOffset, yOffset, xAdvance, yAdvance;
};
struct mine_text_target {
    uint32_t *pixels;
    uint32_t width, height;
    int32_t left, top, right, bottom;
    double x, baseline, xx, xy, yx, yy;
    uint32_t color;
    const uint8_t *mask;
};
uint64_t mine_font_open(const char *name, double points, int bold, int fallback,
                        struct mine_font_info *info);
uint64_t mine_font_open_traits(const char *family, double size, unsigned traits, struct mine_font_info *info);
/* Continuous normalized weight; actual nearest host face or real wght axis.
 * Finite values outside the supported axis range are clamped to that range. */
uint64_t mine_font_open_weight(const char *family, double points, double weight,
                               struct mine_font_info *info);
uint64_t mine_font_open_ui(const char *language, double points, double weight,
                          struct mine_font_info *info);
unsigned mine_font_traits(uint64_t handle);
int mine_font_families(char *names, uint32_t capacity);
void mine_font_close(uint64_t handle);
int32_t mine_font_shape(uint64_t handle, const uint16_t *text, uint32_t length,
                        struct mine_glyph *glyphs, uint32_t capacity, double *advance);
int mine_font_draw(uint64_t handle, const struct mine_glyph *glyphs, uint32_t count,
                   const struct mine_text_target *target);
#ifdef __cplusplus
}
#endif
