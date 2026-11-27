/* SPDX-License-Identifier: MIT -- caller-owned UI commands and opaque GL resources. */
#pragma once
enum { MINE_UI_IMAGE_DISPLAY_ENCODED=0, MINE_UI_IMAGE_LINEAR_SRGB=1 };
#include <stdint.h>
#include "font_abi.h"
#include "color_program.h"
#ifdef __cplusplus
extern "C" {
#endif
typedef uint64_t mine_ui_gpu_handle;
enum { MINE_UI_SOURCE_OVER=0, MINE_UI_COPY=1, MINE_UI_CLEAR=2 };
enum { MINE_UI_NONZERO=0, MINE_UI_EVEN_ODD=1 };
/* Premultiplied sRGB bytes are encoded as 0xAARRGGBB, like Mine bitmaps.
 * Geometry is logical to the supplied affine; scissor is top-left physical
 * pixels. Every command supplies its own state, so no guest GL state leaks in. */
struct mine_ui_gpu_state {
    double xx,xy,yx,yy,tx,ty;
    int32_t left,top,right,bottom;
    uint32_t color, blend;
    uint64_t mask; /* immutable GPU path coverage, 0 means none */
};
struct mine_ui_gpu_point { double x,y; };
struct mine_ui_gpu_rect { double x,y,width,height; };
struct mine_ui_gpu_glyph_key {
    uint64_t font_owner;
    uint32_t glyph,ppem_x,ppem_y;
    int32_t xx,xy,yx,yy; /* 16.16 raster transform, excluding translation */
    uint32_t phase_x,phase_y; /* subpixel raster phase, if used by the caller */
};
struct mine_ui_gpu_glyph_quad {
    uint64_t mask;
    struct mine_ui_gpu_rect destination;
};
struct mine_ui_gpu_stats {
    uint64_t rects,images,paths,glyphs,groups,draw_calls;
    uint64_t upload_bytes,readbacks,resolves;
};
/* These calls require a dedicated current desktop OpenGL 3.3+ context. Create,
 * use and destroy a handle on that same thread/context. EGL/swap belongs to the
 * window backend. FBO/texture IDs are host-only and not shared with guest CGL. */
mine_ui_gpu_handle mine_ui_gpu_create(uint32_t width,uint32_t height,uint32_t samples);
int mine_ui_gpu_destroy(mine_ui_gpu_handle);
int mine_ui_gpu_resize(mine_ui_gpu_handle,uint32_t width,uint32_t height);
/* Starts a new frame, discarding unfinished groups from an abandoned frame. */
int mine_ui_gpu_begin(mine_ui_gpu_handle,uint32_t clear);
/* Redraw a top-down device-pixel rectangle in the retained root attachment.
 * Intermediate effect and clip attachments retain their full sampling area. */
int mine_ui_gpu_begin_region(mine_ui_gpu_handle,uint32_t clear,int left,int top,int right,int bottom);
int mine_ui_gpu_rect(mine_ui_gpu_handle,const struct mine_ui_gpu_state *,const struct mine_ui_gpu_rect *);
/* Image rows are top-down. Only a changed version uploads again. 0 is failure. */
uint64_t mine_ui_gpu_image_upload(mine_ui_gpu_handle,uint64_t image,uint64_t version,
                                 uint32_t width,uint32_t height,uint32_t stride,const uint32_t *pixels);
int mine_ui_gpu_image_release(mine_ui_gpu_handle,uint64_t image);
int mine_ui_gpu_image(mine_ui_gpu_handle,const struct mine_ui_gpu_state *,uint64_t image,
                      const struct mine_ui_gpu_rect *source,const struct mine_ui_gpu_rect *destination,
                      float opacity,int flip_y,int linear);
/* clamp_rect is a top-down source pixel rectangle. Filtering stays inside its
 * half-texel inset, avoiding cross-patch bleeding in nine-slice images. */
int mine_ui_gpu_image_clamped(mine_ui_gpu_handle,const struct mine_ui_gpu_state *,uint64_t image,
                              const struct mine_ui_gpu_rect *source,const struct mine_ui_gpu_rect *destination,
                              float opacity,int flip_y,int linear,const struct mine_ui_gpu_rect *clamp_rect);
struct mine_ui_gpu_slices {
    double image_width,image_height,left,bottom,right,top;
    struct mine_ui_gpu_rect source; /* logical bottom-up NSImage fromRect */
    uint32_t tile,sliced; /* sliced=0: plain source mapping; 1: full-image caps */
};
/* Plain/cropped/nine-slice/tile mapping is evaluated in one GPU quad. Caps and
 * image size are logical units. invert_y reverses destination units BEFORE
 * bottom-up cap mapping (matching NSImage respectFlipped), unlike image flip_y. */
int mine_ui_gpu_image_sliced(mine_ui_gpu_handle,const struct mine_ui_gpu_state *,uint64_t image,
                             const struct mine_ui_gpu_rect *destination,float opacity,
                             int invert_y,int linear,const struct mine_ui_gpu_slices *);
struct mine_ui_gpu_gradient_stop { double location,red,green,blue,alpha; };
enum { MINE_UI_GRADIENT_LINEAR=0, MINE_UI_GRADIENT_FOCAL=1,
       MINE_UI_GRADIENT_RADIAL=2, MINE_UI_GRADIENT_ANGULAR=3 };
enum { MINE_UI_GRADIENT_REPEAT=1, MINE_UI_GRADIENT_MIRROR=2, MINE_UI_GRADIENT_LINEAR_COLOR=4 };
struct mine_ui_gpu_gradient {
    double center_x,center_y,axis_x,axis_y,denominator;
    uint32_t radial,reserved;
};
int mine_ui_gpu_gradient(mine_ui_gpu_handle,const struct mine_ui_gpu_state *,
                         const struct mine_ui_gpu_rect *bounds,const struct mine_ui_gpu_gradient *,
                         const struct mine_ui_gpu_gradient_stop *,uint32_t stop_count);
/* Each contour is a closed polygon, contour_ends contains exclusive indices.
 * The caller may flatten cubics/expand strokes but never rasterizes coverage. */
int mine_ui_gpu_path(mine_ui_gpu_handle,const struct mine_ui_gpu_state *,
                     const struct mine_ui_gpu_point *,uint32_t point_count,
                     const uint32_t *contour_ends,uint32_t contour_count,uint32_t fill_rule);
/* The new mask intersects the geometry with state.scissor and state.mask.
 * Passing mask=0 implements replacement. The result owns independent coverage. */
uint64_t mine_ui_gpu_clip_path(mine_ui_gpu_handle,const struct mine_ui_gpu_state *,
                               const struct mine_ui_gpu_point *,uint32_t point_count,
                               const uint32_t *contour_ends,uint32_t contour_count,uint32_t fill_rule);
int mine_ui_gpu_clip_release(mine_ui_gpu_handle,uint64_t mask);
uint64_t mine_ui_gpu_glyph_mask(mine_ui_gpu_handle,const struct mine_ui_gpu_glyph_key *,
                               uint32_t width,uint32_t height,uint32_t stride,const uint8_t *coverage);
uint64_t mine_ui_gpu_glyph_lookup(mine_ui_gpu_handle,const struct mine_ui_gpu_glyph_key *);
int mine_ui_gpu_glyphs(mine_ui_gpu_handle,const struct mine_ui_gpu_state *,
                       const struct mine_ui_gpu_glyph_quad *,uint32_t count);
/* Font backend emits real-owner coverage to the atlas and GPU quads. The
 * target bitmap pointer may be NULL; target.mask must be NULL (use GPU mask). */
int mine_ui_gpu_font_draw(mine_ui_gpu_handle,uint64_t base_font,const struct mine_glyph *,
                          uint32_t count,const struct mine_text_target *,uint64_t mask);
int mine_ui_gpu_group_begin(mine_ui_gpu_handle);
int mine_ui_gpu_group_end(mine_ui_gpu_handle,float opacity);
/* Persistent scaled subtree attachments. Begin switches to a layer-local
 * target; end resolves it and restores the enclosing target, including groups
 * and damage. Dimensions are physical pixels. No CPU pixel transfer occurs. */
uint64_t mine_ui_gpu_raster_begin(mine_ui_gpu_handle,uint64_t raster,uint32_t width,uint32_t height);
int mine_ui_gpu_raster_end(mine_ui_gpu_handle,uint64_t raster,int commit);
int mine_ui_gpu_raster_draw(mine_ui_gpu_handle,const struct mine_ui_gpu_state *,uint64_t raster,
                            const struct mine_ui_gpu_rect *destination,float opacity,int flip_y,int linear);
int mine_ui_gpu_raster_release(mine_ui_gpu_handle,uint64_t raster);
struct mine_ui_gpu_raster_stats {
    uint64_t creates,builds,draws,releases,live,pixels;
};
int mine_ui_gpu_raster_get_stats(mine_ui_gpu_handle,struct mine_ui_gpu_raster_stats *);
enum { MINE_UI_EFFECT_BLUR=0, MINE_UI_EFFECT_DROP_SHADOW=1,
       MINE_UI_EFFECT_INNER_SHADOW=2, MINE_UI_EFFECT_ALPHA_MASK=3, MINE_UI_EFFECT_OPAQUE_BLUR=4,
       MINE_UI_EFFECT_BLEND=6, MINE_UI_EFFECT_GROUP=7, MINE_UI_EFFECT_PROJECTIVE=8, MINE_UI_EFFECT_COLOR=9 };
enum { MINE_UI_SHADOW_ONLY=1, MINE_UI_SHADOW_ABOVE=2, MINE_UI_SHADOW_INVERTS_ALPHA=4 };
struct mine_ui_gpu_effect {
    double radius, offset_x, offset_y; /* physical pixels, positive Y downward */
    uint32_t kind, color, options; /* BLEND uses a CGBlendMode in options */
};
/* Only PROJECTIVE carries this extension. Its inverse maps framebuffer coordinates (Y up). */
struct mine_ui_gpu_projective_effect {
    struct mine_ui_gpu_effect base;
    double inverse[3][3];
};
/* COLOR carries a fixed-size, pointer-free command for native and translated guests. */
struct mine_ui_gpu_color_effect {
    struct mine_ui_gpu_effect base;
    double position[2][3]; /* framebuffer pixel -> view-local logical position */
    float uniforms[MINE_COLOR_UNIFORMS][4];
    struct mine_color_program program;
};
/* Draw into an isolated transparent attachment. ALPHA_MASK consumes two
 * attachments, with the mask drawn in the most recent one. */
int mine_ui_gpu_effect_begin(mine_ui_gpu_handle);
/* A valid end consumes its attachment(s) even if composition fails. */
int mine_ui_gpu_effect_end(mine_ui_gpu_handle,const struct mine_ui_gpu_state *,
                           const struct mine_ui_gpu_effect *);
int mine_ui_gpu_effect_cancel(mine_ui_gpu_handle);
/* Resolve returns a host GL texture in bottom-up framebuffer orientation. */
int mine_ui_gpu_texture(mine_ui_gpu_handle,uint32_t *texture,uint32_t *width,uint32_t *height);
int mine_ui_gpu_present(mine_ui_gpu_handle,uint32_t target_fbo,uint32_t width,uint32_t height);
int mine_ui_gpu_get_stats(mine_ui_gpu_handle,struct mine_ui_gpu_stats *);
/* Explicit diagnostic only: outputs top-down 0xAARRGGBB. Never used to present. */
int mine_ui_gpu_readback(mine_ui_gpu_handle,uint32_t *pixels,uint32_t capacity);
/* Guest bridge only (not a native renderer/current-context API): draw
 * arguments are owned until replay. Resource/readback barriers stay synchronous.
 * End reports replay failures; cancel discards pending draws. Every call restores
 * the caller's GL context before returning, including calls inside a batch. */
int mine_ui_gpu_batch_begin(mine_ui_gpu_handle);
int mine_ui_gpu_batch_end(mine_ui_gpu_handle);
int mine_ui_gpu_batch_cancel(mine_ui_gpu_handle);
#ifdef __cplusplus
}
#endif
