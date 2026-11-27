/* SPDX-License-Identifier: MIT
 * Proposed private ABI for CoreGraphics/CoreText reuse of Mine's existing
 * native Face/Typeface registry. Private candidate approved by Root for testing.
 * No FT_Face, C++ object, CF object or borrowed native pointer crosses this ABI.
 */
#pragma once
#include <stdint.h>
#include "font_abi.h"
#ifdef __cplusplus
extern "C" {
#endif

enum mine_font_catalog_query {
    MINE_FONT_CATALOG_ALL=0,
    MINE_FONT_CATALOG_FAMILY=1,
    MINE_FONT_CATALOG_DISPLAY_NAME=2,
    MINE_FONT_CATALOG_POSTSCRIPT_NAME=3,
    MINE_FONT_CATALOG_FILE=4
};
enum mine_font_string_property {
    MINE_FONT_STRING_FILE=0,
    MINE_FONT_STRING_FAMILY=1,
    MINE_FONT_STRING_DISPLAY_NAME=2,
    MINE_FONT_STRING_POSTSCRIPT_NAME=3,
    MINE_FONT_STRING_STYLE=4
};
/* Same project bit layout already used by mine_font_open_traits/font_traits.
 * These are NOT CTFontSymbolicTraits; CoreText performs its own mapping. */
enum { MINE_FONT_ITALIC=1u, MINE_FONT_BOLD=2u };
struct mine_font_descriptor_info {
    int64_t face_index; /* Real file face index; TTC enumeration uses that order. */
    uint32_t traits,reserved; /* MINE_FONT_ITALIC/BOLD project bits above. */
    double weight,slant; /* Normalized font traits; regular/upright are zero. */
};
struct mine_font_face_info {
    int64_t face_index;
    uint32_t units_per_em,glyph_count,traits,reserved; /* Same project trait bits. */
    /* Point-space metrics. descent remains signed like existing font_abi.h. */
    double ascent,descent,leading,weight,slant;
};

/* Catalogs are native immutable snapshots, independent of font handles.
 * Empty match: valid nonzero catalog and count0; error: handle0/count-1.
 * FILE enumerates real faces in a font file, not arbitrary Fontconfig order. */
uint64_t mine_font_catalog_create(uint32_t query,const char *value);
uint64_t mine_font_catalog_create_cascade(uint64_t font,const char *const *languages,uint32_t count);
int32_t mine_font_catalog_count(uint64_t catalog);
int mine_font_catalog_info(uint64_t catalog,uint32_t index,struct mine_font_descriptor_info *);
/* String length result includes its NUL; insufficient capacity does not write.
 * -1 is error; absent optional string is 0. No truncation or fake font path. */
int64_t mine_font_catalog_string(uint64_t catalog,uint32_t index,uint32_t property,
                                char *utf8,uint64_t capacity);
void mine_font_catalog_destroy(uint64_t catalog);

/* SFNT post.isFixedPitch for the selected face; -1 when unavailable. */
int mine_host_font_file_fixed_pitch(const char *file,int64_t index);

/* Returns an owned handle in the SAME existing native font registry, released
 * by mine_font_close. Memory input is copied/shared into native owned storage.
 * Guest provider release callbacks stay guest-side, outside fontMutex. */
uint64_t mine_font_open_file(const char *file,int64_t index,double points);
uint64_t mine_font_open_memory(const void *bytes,uint64_t length,int64_t index,double points);
/* New owned handle of primary/fallback face. size0 preserves source size.
 * Faces at different point sizes never share a mutable FT raster size. */
uint64_t mine_font_copy_face(uint64_t font,uint32_t slot,double points);
int mine_font_face_info(uint64_t font,uint32_t slot,struct mine_font_face_info *);
int64_t mine_font_face_string(uint64_t font,uint32_t slot,uint32_t property,
                             char *utf8,uint64_t capacity);

/* Count/byte count result is required capacity; -1 is error or missing table.
 * NULL/zero output queries size. Insufficient capacity does not write. */
int32_t mine_font_table_tags(uint64_t font,uint32_t *tags,uint32_t capacity);
int64_t mine_font_copy_table(uint64_t font,uint32_t tag,void *bytes,uint64_t capacity);
int mine_font_map_scalars(uint64_t font,const uint32_t *scalars,uint32_t count,uint32_t *glyphs);
/* Complete primary-face Unicode cmap coverage, no font fallback. Sorted,
 * disjoint maximal runs of valid Unicode scalars with nonzero glyph indices.
 * Query/short-buffer semantics match table_tags: return required range count;
 * insufficient capacity leaves every caller-owned output byte untouched.
 * No Unicode cmap returns count0; invalid handle/failure returns -1. */
struct mine_font_cmap_range { uint32_t first,length; };
int32_t mine_font_cmap_ranges(uint64_t font,struct mine_font_cmap_range *ranges,uint32_t capacity);

int64_t mine_font_glyph_name(uint64_t font,uint32_t glyph,char *utf8,uint64_t capacity);
uint32_t mine_font_glyph_with_name(uint64_t font,const char *name);

struct mine_font_glyph_metrics {
    double advance_x,advance_y;
    double x_min,y_min,width,height;
    double vertical_advance,vertical_origin_x,vertical_origin_y;
};
/* Unhinted point-space metrics/outlines of the handle's immutable point size. */
int mine_font_glyph_metrics(uint64_t font,const uint32_t *glyphs,uint32_t count,
                            struct mine_font_glyph_metrics *metrics);
enum mine_font_path_operation {
    MINE_FONT_PATH_MOVE=0,MINE_FONT_PATH_LINE=1,MINE_FONT_PATH_QUADRATIC=2,
    MINE_FONT_PATH_CUBIC=3,MINE_FONT_PATH_CLOSE=4
};
struct mine_font_path_element {
    uint32_t operation,reserved;
    double x[3],y[3];
};
int32_t mine_font_glyph_outline(uint64_t font,uint32_t glyph,
                               struct mine_font_path_element *elements,uint32_t capacity);

enum mine_font_shape_direction {
    MINE_FONT_DIRECTION_AUTO=0,MINE_FONT_DIRECTION_LTR=1,MINE_FONT_DIRECTION_RTL=2,
    MINE_FONT_DIRECTION_TTB=3,MINE_FONT_DIRECTION_BTT=4
};
enum { MINE_FONT_SHAPE_NO_FALLBACK=1u };
/* Output metadata for shape_with_options only. Legacy mine_font_shape keeps
 * every mine_glyph.reserved zero, including this bit. */
enum { MINE_FONT_GLYPH_UNSAFE_TO_BREAK=1u };
struct mine_font_feature {
    uint32_t tag,value,start,end; /* OpenType tag + original UTF16 range. */
};
struct mine_font_shape_options {
    uint32_t direction,script; /* script0 guesses; other values are ISO15924 tags. */
    uint32_t feature_count,flags; /* Only MINE_FONT_SHAPE_NO_FALLBACK is accepted. */
    const char *language; /* Optional UTF8 BCP47; copied/used only for this call. */
    const struct mine_font_feature *features;
};
/* Existing shape behavior/output format remains unchanged. This variant adds
 * explicit options and a span within the original UTF16 buffer. Output cluster
 * indices remain relative to that full buffer; font_slot retains real owners.
 * A second call with NULL glyphs/zero capacity queries the count as before. */
int32_t mine_font_shape_with_options(uint64_t font,const uint16_t *text,uint32_t length,
    uint32_t start,uint32_t count,const struct mine_font_shape_options *,
    struct mine_glyph *glyphs,uint32_t capacity,double *advance);

struct mine_font_variation { uint32_t tag,reserved; double value; };
/* Real FT variation-axis values. Static fonts return count0. Short capacity
 * leaves output untouched; values/tags are not fabricated for a static font. */
int32_t mine_font_variations(uint64_t font,struct mine_font_variation *values,uint32_t capacity);
/* New owned font; source size is retained when points0. Starts with the source
 * instance's real coordinates, then applies requested known axes, clamped to
 * their real min/max. Source points/variations remain immutable. */
uint64_t mine_font_copy_variations(uint64_t font,const struct mine_font_variation *values,
                                  uint32_t count,double points);

#ifdef __cplusplus
}
#endif
