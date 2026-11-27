/* SPDX-License-Identifier: MIT -- typed forwarding to the existing native font registry. */
#include <mine/font_data_abi.h>
extern uint64_t mine_host_font_catalog_create(uint32_t kind,const char *value);
uint64_t mine_font_catalog_create(uint32_t kind,const char *value) {return mine_host_font_catalog_create(kind,value);}
extern uint64_t mine_host_font_catalog_create_cascade(uint64_t,const char *const *,uint32_t);
uint64_t mine_font_catalog_create_cascade(uint64_t font,const char *const *languages,uint32_t count) {
    return mine_host_font_catalog_create_cascade(font,languages,count);
}
extern int32_t mine_host_font_catalog_count(uint64_t catalog);
int32_t mine_font_catalog_count(uint64_t catalog) {return mine_host_font_catalog_count(catalog);}
extern int mine_host_font_catalog_info(uint64_t catalog,uint32_t index,struct mine_font_descriptor_info *out);
int mine_font_catalog_info(uint64_t catalog,uint32_t index,struct mine_font_descriptor_info *out) {return mine_host_font_catalog_info(catalog,index,out);}
extern int64_t mine_host_font_catalog_string(uint64_t catalog,uint32_t index,uint32_t key,char *bytes,uint64_t cap);
int64_t mine_font_catalog_string(uint64_t catalog,uint32_t index,uint32_t key,char *bytes,uint64_t cap) {return mine_host_font_catalog_string(catalog,index,key,bytes,cap);}

extern void mine_host_font_catalog_destroy(uint64_t);
void mine_font_catalog_destroy(uint64_t h) {mine_host_font_catalog_destroy(h);}
extern uint64_t mine_host_font_open_file(const char *path,int64_t index,double size);
uint64_t mine_font_open_file(const char *path,int64_t index,double size) {return mine_host_font_open_file(path,index,size);}
extern uint64_t mine_host_font_open_memory(const void *bytes,uint64_t length,int64_t index,double size);
uint64_t mine_font_open_memory(const void *bytes,uint64_t length,int64_t index,double size) {return mine_host_font_open_memory(bytes,length,index,size);}
extern uint64_t mine_host_font_copy_face(uint64_t font,uint32_t slot,double size);
uint64_t mine_font_copy_face(uint64_t font,uint32_t slot,double size) {return mine_host_font_copy_face(font,slot,size);}
extern int mine_host_font_face_info(uint64_t font,uint32_t slot,struct mine_font_face_info *out);
int mine_font_face_info(uint64_t font,uint32_t slot,struct mine_font_face_info *out) {return mine_host_font_face_info(font,slot,out);}
extern int64_t mine_host_font_face_string(uint64_t font,uint32_t slot,uint32_t key,char *bytes,uint64_t cap);
int64_t mine_font_face_string(uint64_t font,uint32_t slot,uint32_t key,char *bytes,uint64_t cap) {return mine_host_font_face_string(font,slot,key,bytes,cap);}
extern int32_t mine_host_font_table_tags(uint64_t font,uint32_t *tags,uint32_t cap);
int32_t mine_font_table_tags(uint64_t font,uint32_t *tags,uint32_t cap) {return mine_host_font_table_tags(font,tags,cap);}
extern int64_t mine_host_font_copy_table(uint64_t font,uint32_t tag,void *bytes,uint64_t cap);
int64_t mine_font_copy_table(uint64_t font,uint32_t tag,void *bytes,uint64_t cap) {return mine_host_font_copy_table(font,tag,bytes,cap);}
extern int mine_host_font_map_scalars(uint64_t font,const uint32_t *scalars,uint32_t count,uint32_t *glyphs);
int mine_font_map_scalars(uint64_t font,const uint32_t *scalars,uint32_t count,uint32_t *glyphs) {return mine_host_font_map_scalars(font,scalars,count,glyphs);}
extern int64_t mine_host_font_glyph_name(uint64_t font,uint32_t glyph,char *name,uint64_t cap);
int64_t mine_font_glyph_name(uint64_t font,uint32_t glyph,char *name,uint64_t cap) {return mine_host_font_glyph_name(font,glyph,name,cap);}
extern uint32_t mine_host_font_glyph_with_name(uint64_t font,const char *name);
uint32_t mine_font_glyph_with_name(uint64_t font,const char *name) {return mine_host_font_glyph_with_name(font,name);}
extern int mine_host_font_glyph_metrics(uint64_t font,const uint32_t *glyphs,uint32_t count,struct mine_font_glyph_metrics *out);
int mine_font_glyph_metrics(uint64_t font,const uint32_t *glyphs,uint32_t count,struct mine_font_glyph_metrics *out) {return mine_host_font_glyph_metrics(font,glyphs,count,out);}
extern int32_t mine_host_font_glyph_outline(uint64_t font,uint32_t glyph,struct mine_font_path_element *elements,uint32_t cap);
int32_t mine_font_glyph_outline(uint64_t font,uint32_t glyph,struct mine_font_path_element *elements,uint32_t cap) {return mine_host_font_glyph_outline(font,glyph,elements,cap);}
extern int32_t mine_host_font_shape_with_options(uint64_t font,const uint16_t *text,uint32_t length,uint32_t start,uint32_t count,
    const struct mine_font_shape_options *options,struct mine_glyph *glyphs,uint32_t capacity,double *advance);
int32_t mine_font_shape_with_options(uint64_t font,const uint16_t *text,uint32_t length,uint32_t start,uint32_t count,
    const struct mine_font_shape_options *options,struct mine_glyph *glyphs,uint32_t capacity,double *advance) {return mine_host_font_shape_with_options
    (font,text,length,start,count,options,glyphs,capacity,advance);}
extern int32_t mine_host_font_variations(uint64_t font,struct mine_font_variation *values,uint32_t cap);
int32_t mine_font_variations(uint64_t font,struct mine_font_variation *values,uint32_t cap) {return mine_host_font_variations(font,values,cap);}
extern uint64_t mine_host_font_copy_variations(uint64_t font,const struct mine_font_variation *values,uint32_t count,double size);
uint64_t mine_font_copy_variations(uint64_t font,const struct mine_font_variation *values,uint32_t count,double size) {return mine_host_font_copy_variations(font,values,count,size);}

extern int32_t mine_host_font_cmap_ranges(uint64_t font,struct mine_font_cmap_range *ranges,uint32_t capacity);
int32_t mine_font_cmap_ranges(uint64_t font,struct mine_font_cmap_range *ranges,uint32_t capacity) {
    return mine_host_font_cmap_ranges(font,ranges,capacity);
}
