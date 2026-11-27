/* SPDX-License-Identifier: MIT -- guest calls enter the dedicated host UI context. */
#include <mine/ui_window_abi.h>
extern mine_ui_gpu_handle mine_host_ui_gpu_create(uint32_t w,uint32_t h,uint32_t samples);
mine_ui_gpu_handle mine_ui_gpu_create(uint32_t w,uint32_t h,uint32_t samples) { return mine_host_ui_gpu_create(w,h,samples); }
extern mine_ui_gpu_handle mine_host_ui_gpu_window_create(int64_t window,uint32_t w,uint32_t h,uint32_t scale,uint32_t samples);
mine_ui_gpu_handle mine_ui_gpu_window_create(int64_t window,uint32_t w,uint32_t h,uint32_t scale,uint32_t samples) { return mine_host_ui_gpu_window_create(window,w,h,scale,samples); }
extern int mine_host_ui_gpu_window_close(mine_ui_gpu_handle,int64_t) __attribute__((weak_import));
int mine_ui_gpu_window_close(mine_ui_gpu_handle h,int64_t number) {
    return mine_host_ui_gpu_window_close ? mine_host_ui_gpu_window_close(h,number) : -1;
}
extern int mine_host_ui_gpu_destroy(mine_ui_gpu_handle h);
int mine_ui_gpu_destroy(mine_ui_gpu_handle h) { return mine_host_ui_gpu_destroy(h); }
extern int mine_host_ui_gpu_window_resize(mine_ui_gpu_handle h,uint32_t w,uint32_t height,uint32_t scale);
int mine_ui_gpu_window_resize(mine_ui_gpu_handle h,uint32_t w,uint32_t height,uint32_t scale) { return mine_host_ui_gpu_window_resize(h,w,height,scale); }
extern int mine_host_ui_gpu_window_present(mine_ui_gpu_handle h);
int mine_ui_gpu_window_present(mine_ui_gpu_handle h) { return mine_host_ui_gpu_window_present(h); }
extern int mine_host_ui_gpu_resize(mine_ui_gpu_handle h,uint32_t w,uint32_t height);
int mine_ui_gpu_resize(mine_ui_gpu_handle h,uint32_t w,uint32_t height) { return mine_host_ui_gpu_resize(h,w,height); }
extern int mine_host_ui_gpu_begin(mine_ui_gpu_handle h,uint32_t color);
int mine_ui_gpu_begin(mine_ui_gpu_handle h,uint32_t color) { return mine_host_ui_gpu_begin(h,color); }
extern int mine_host_ui_gpu_begin_region(mine_ui_gpu_handle,uint32_t,int,int,int,int);
int mine_ui_gpu_begin_region(mine_ui_gpu_handle h,uint32_t color,int left,int top,int right,int bottom) {
    return mine_host_ui_gpu_begin_region(h,color,left,top,right,bottom);
}
extern int mine_host_ui_gpu_rect(mine_ui_gpu_handle h,const struct mine_ui_gpu_state *s,const struct mine_ui_gpu_rect *r);
int mine_ui_gpu_rect(mine_ui_gpu_handle h,const struct mine_ui_gpu_state *s,const struct mine_ui_gpu_rect *r) { return mine_host_ui_gpu_rect(h,s,r); }
extern uint64_t mine_host_ui_gpu_image_upload(mine_ui_gpu_handle h,uint64_t image,uint64_t version,uint32_t w,uint32_t height,uint32_t stride,const uint32_t *pixels);
uint64_t mine_ui_gpu_image_upload(mine_ui_gpu_handle h,uint64_t image,uint64_t version,uint32_t w,uint32_t height,uint32_t stride,const uint32_t *pixels) { return mine_host_ui_gpu_image_upload(h,image,version,w,height,stride,pixels); }
extern int mine_host_ui_gpu_image_release(mine_ui_gpu_handle h,uint64_t image);
extern int mine_host_ui_gpu_image_clamped(mine_ui_gpu_handle h,const struct mine_ui_gpu_state *s,uint64_t image,const struct mine_ui_gpu_rect *source,const struct mine_ui_gpu_rect *destination,float alpha,int flip,int linear,const struct mine_ui_gpu_rect *clamp);
int mine_ui_gpu_image_clamped(mine_ui_gpu_handle h,const struct mine_ui_gpu_state *s,uint64_t image,const struct mine_ui_gpu_rect *source,const struct mine_ui_gpu_rect *destination,float alpha,int flip,int linear,const struct mine_ui_gpu_rect *clamp) { return mine_host_ui_gpu_image_clamped(h,s,image,source,destination,alpha,flip,linear,clamp); }
extern int mine_host_ui_gpu_image_sliced(mine_ui_gpu_handle h,const struct mine_ui_gpu_state *s,uint64_t image,const struct mine_ui_gpu_rect *destination,float alpha,int invert,int linear,const struct mine_ui_gpu_slices *slices);
int mine_ui_gpu_image_sliced(mine_ui_gpu_handle h,const struct mine_ui_gpu_state *s,uint64_t image,const struct mine_ui_gpu_rect *destination,float alpha,int invert,int linear,const struct mine_ui_gpu_slices *slices) { return mine_host_ui_gpu_image_sliced(h,s,image,destination,alpha,invert,linear,slices); }
extern int mine_host_ui_gpu_gradient(mine_ui_gpu_handle h,const struct mine_ui_gpu_state *s,const struct mine_ui_gpu_rect *bounds,const struct mine_ui_gpu_gradient *gradient,const struct mine_ui_gpu_gradient_stop *stops,uint32_t count);
int mine_ui_gpu_gradient(mine_ui_gpu_handle h,const struct mine_ui_gpu_state *s,const struct mine_ui_gpu_rect *bounds,const struct mine_ui_gpu_gradient *gradient,const struct mine_ui_gpu_gradient_stop *stops,uint32_t count) { return mine_host_ui_gpu_gradient(h,s,bounds,gradient,stops,count); }
int mine_ui_gpu_image_release(mine_ui_gpu_handle h,uint64_t image) { return mine_host_ui_gpu_image_release(h,image); }
extern int mine_host_ui_gpu_image(mine_ui_gpu_handle h,const struct mine_ui_gpu_state *s,uint64_t image,const struct mine_ui_gpu_rect *source,const struct mine_ui_gpu_rect *destination,float opacity,int flip,int linear);
int mine_ui_gpu_image(mine_ui_gpu_handle h,const struct mine_ui_gpu_state *s,uint64_t image,const struct mine_ui_gpu_rect *source,const struct mine_ui_gpu_rect *destination,float opacity,int flip,int linear) { return mine_host_ui_gpu_image(h,s,image,source,destination,opacity,flip,linear); }
extern int mine_host_ui_gpu_path(mine_ui_gpu_handle h,const struct mine_ui_gpu_state *s,const struct mine_ui_gpu_point *p,uint32_t n,const uint32_t *ends,uint32_t contours,uint32_t rule);
int mine_ui_gpu_path(mine_ui_gpu_handle h,const struct mine_ui_gpu_state *s,const struct mine_ui_gpu_point *p,uint32_t n,const uint32_t *ends,uint32_t contours,uint32_t rule) { return mine_host_ui_gpu_path(h,s,p,n,ends,contours,rule); }
extern uint64_t mine_host_ui_gpu_clip_path(mine_ui_gpu_handle h,const struct mine_ui_gpu_state *s,const struct mine_ui_gpu_point *p,uint32_t n,const uint32_t *ends,uint32_t contours,uint32_t rule);
uint64_t mine_ui_gpu_clip_path(mine_ui_gpu_handle h,const struct mine_ui_gpu_state *s,const struct mine_ui_gpu_point *p,uint32_t n,const uint32_t *ends,uint32_t contours,uint32_t rule) { return mine_host_ui_gpu_clip_path(h,s,p,n,ends,contours,rule); }
extern int mine_host_ui_gpu_clip_release(mine_ui_gpu_handle h,uint64_t mask);
int mine_ui_gpu_clip_release(mine_ui_gpu_handle h,uint64_t mask) { return mine_host_ui_gpu_clip_release(h,mask); }
extern uint64_t mine_host_ui_gpu_glyph_mask(mine_ui_gpu_handle h,const struct mine_ui_gpu_glyph_key *key,uint32_t w,uint32_t height,uint32_t stride,const uint8_t *coverage);
uint64_t mine_ui_gpu_glyph_mask(mine_ui_gpu_handle h,const struct mine_ui_gpu_glyph_key *key,uint32_t w,uint32_t height,uint32_t stride,const uint8_t *coverage) { return mine_host_ui_gpu_glyph_mask(h,key,w,height,stride,coverage); }
extern int mine_host_ui_gpu_glyphs(mine_ui_gpu_handle h,const struct mine_ui_gpu_state *s,const struct mine_ui_gpu_glyph_quad *quads,uint32_t n);
int mine_ui_gpu_glyphs(mine_ui_gpu_handle h,const struct mine_ui_gpu_state *s,const struct mine_ui_gpu_glyph_quad *quads,uint32_t n) { return mine_host_ui_gpu_glyphs(h,s,quads,n); }
extern int mine_host_ui_gpu_group_begin(mine_ui_gpu_handle h);
int mine_ui_gpu_group_begin(mine_ui_gpu_handle h) { return mine_host_ui_gpu_group_begin(h); }
extern int mine_host_ui_gpu_group_end(mine_ui_gpu_handle h,float opacity);
int mine_ui_gpu_group_end(mine_ui_gpu_handle h,float opacity) { return mine_host_ui_gpu_group_end(h,opacity); }
extern uint64_t mine_host_ui_gpu_raster_begin(mine_ui_gpu_handle,uint64_t,uint32_t,uint32_t);
uint64_t mine_ui_gpu_raster_begin(mine_ui_gpu_handle h,uint64_t raster,uint32_t w,uint32_t height) { return mine_host_ui_gpu_raster_begin(h,raster,w,height); }
extern int mine_host_ui_gpu_raster_end(mine_ui_gpu_handle,uint64_t,int);
int mine_ui_gpu_raster_end(mine_ui_gpu_handle h,uint64_t raster,int commit) { return mine_host_ui_gpu_raster_end(h,raster,commit); }
extern int mine_host_ui_gpu_raster_draw(mine_ui_gpu_handle,const struct mine_ui_gpu_state *,uint64_t,const struct mine_ui_gpu_rect *,float,int,int);
int mine_ui_gpu_raster_draw(mine_ui_gpu_handle h,const struct mine_ui_gpu_state *state,uint64_t raster,const struct mine_ui_gpu_rect *destination,float opacity,int flip,int linear) { return mine_host_ui_gpu_raster_draw(h,state,raster,destination,opacity,flip,linear); }
extern int mine_host_ui_gpu_raster_release(mine_ui_gpu_handle,uint64_t);
int mine_ui_gpu_raster_release(mine_ui_gpu_handle h,uint64_t raster) { return mine_host_ui_gpu_raster_release(h,raster); }
extern int mine_host_ui_gpu_raster_get_stats(mine_ui_gpu_handle,struct mine_ui_gpu_raster_stats *);
int mine_ui_gpu_raster_get_stats(mine_ui_gpu_handle h,struct mine_ui_gpu_raster_stats *stats) { return mine_host_ui_gpu_raster_get_stats(h,stats); }
extern int mine_host_ui_gpu_effect_begin(mine_ui_gpu_handle h);
int mine_ui_gpu_effect_begin(mine_ui_gpu_handle h) { return mine_host_ui_gpu_effect_begin(h); }
extern int mine_host_ui_gpu_effect_end(mine_ui_gpu_handle h,const struct mine_ui_gpu_state *s,const struct mine_ui_gpu_effect *e);
int mine_ui_gpu_effect_end(mine_ui_gpu_handle h,const struct mine_ui_gpu_state *s,const struct mine_ui_gpu_effect *e) { return mine_host_ui_gpu_effect_end(h,s,e); }
extern int mine_host_ui_gpu_effect_cancel(mine_ui_gpu_handle h);
int mine_ui_gpu_effect_cancel(mine_ui_gpu_handle h) { return mine_host_ui_gpu_effect_cancel(h); }
extern int mine_host_ui_gpu_get_stats(mine_ui_gpu_handle h,struct mine_ui_gpu_stats *stats);
int mine_ui_gpu_get_stats(mine_ui_gpu_handle h,struct mine_ui_gpu_stats *stats) { return mine_host_ui_gpu_get_stats(h,stats); }
extern int mine_host_ui_gpu_readback(mine_ui_gpu_handle h,uint32_t *pixels,uint32_t n);
int mine_ui_gpu_readback(mine_ui_gpu_handle h,uint32_t *pixels,uint32_t n) { return mine_host_ui_gpu_readback(h,pixels,n); }
extern int mine_host_ui_gpu_font_draw(mine_ui_gpu_handle h,uint64_t font,const struct mine_glyph *glyphs,uint32_t n,const struct mine_text_target *target,uint64_t mask);
int mine_ui_gpu_font_draw(mine_ui_gpu_handle h,uint64_t font,const struct mine_glyph *glyphs,uint32_t n,const struct mine_text_target *target,uint64_t mask) { return mine_host_ui_gpu_font_draw(h,font,glyphs,n,target,mask); }

extern int mine_host_ui_gpu_batch_begin(mine_ui_gpu_handle);
int mine_ui_gpu_batch_begin(mine_ui_gpu_handle h) { return mine_host_ui_gpu_batch_begin(h); }
extern int mine_host_ui_gpu_batch_end(mine_ui_gpu_handle);
int mine_ui_gpu_batch_end(mine_ui_gpu_handle h) { return mine_host_ui_gpu_batch_end(h); }
extern int mine_host_ui_gpu_batch_cancel(mine_ui_gpu_handle);
int mine_ui_gpu_batch_cancel(mine_ui_gpu_handle h) { return mine_host_ui_gpu_batch_cancel(h); }
