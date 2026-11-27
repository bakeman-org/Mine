/* SPDX-License-Identifier: MIT -- primitive transitions to real Native Metal backend. */
#include <mine/metal_abi.h>
extern int mine_host_metal_device_create(uint32_t a0, mine_metal_handle * a1, mine_metal_device_info * a2, char * a3, size_t a4);
int mine_metal_device_create(uint32_t a0, mine_metal_handle * a1, mine_metal_device_info * a2, char * a3, size_t a4) { return mine_host_metal_device_create(a0,a1,a2,a3,a4); }
extern int mine_host_metal_device_info_get(mine_metal_handle a0, mine_metal_device_info * a1, char * a2, size_t a3);
int mine_metal_device_info_get(mine_metal_handle a0, mine_metal_device_info * a1, char * a2, size_t a3) { return mine_host_metal_device_info_get(a0,a1,a2,a3); }
extern int mine_host_metal_queue_create(mine_metal_handle a0, mine_metal_handle * a1, char * a2, size_t a3);
int mine_metal_queue_create(mine_metal_handle a0, mine_metal_handle * a1, char * a2, size_t a3) { return mine_host_metal_queue_create(a0,a1,a2,a3); }
extern int mine_host_metal_library_create(mine_metal_handle a0, const void * a1, size_t a2, mine_metal_handle * a3, char * a4, size_t a5);
int mine_metal_library_create(mine_metal_handle a0, const void * a1, size_t a2, mine_metal_handle * a3, char * a4, size_t a5) { return mine_host_metal_library_create(a0,a1,a2,a3,a4,a5); }
int mine_metal_library_create_options(mine_metal_handle device,const void *source,size_t size,const mine_metal_source_options *options,mine_metal_handle *out,char *diagnostic,size_t capacity) {
    return mine_host_metal_library_create_options(device,source,size,options,out,diagnostic,capacity);
}
extern int mine_host_metal_library_count(mine_metal_handle a0, uint64_t * a1, char * a2, size_t a3);
int mine_metal_library_count(mine_metal_handle a0, uint64_t * a1, char * a2, size_t a3) { return mine_host_metal_library_count(a0,a1,a2,a3); }
extern int mine_host_metal_library_entry(mine_metal_handle a0, uint64_t a1, mine_metal_function_info * a2, char * a3, size_t a4);
int mine_metal_library_entry(mine_metal_handle a0, uint64_t a1, mine_metal_function_info * a2, char * a3, size_t a4) { return mine_host_metal_library_entry(a0,a1,a2,a3,a4); }
extern int mine_host_metal_function_create(mine_metal_handle a0, const char * a1, mine_metal_handle * a2, mine_metal_function_info * a3, char * a4, size_t a5);
int mine_metal_function_create(mine_metal_handle a0, const char * a1, mine_metal_handle * a2, mine_metal_function_info * a3, char * a4, size_t a5) { return mine_host_metal_function_create(a0,a1,a2,a3,a4,a5); }
int mine_metal_function_create_constants(mine_metal_handle library,const char *name,const struct mine_shader_constant *values,
        size_t count,mine_metal_handle *out,mine_metal_function_info *info,char *diagnostic,size_t capacity) {
    return mine_host_metal_function_create_constants(library,name,values,count,out,info,diagnostic,capacity);
}
extern int mine_host_metal_function_words(mine_metal_handle a0, uint32_t * a1, uint64_t a2, uint64_t * a3, char * a4, size_t a5);
int mine_metal_function_words(mine_metal_handle a0, uint32_t * a1, uint64_t a2, uint64_t * a3, char * a4, size_t a5) { return mine_host_metal_function_words(a0,a1,a2,a3,a4,a5); }
extern int mine_host_metal_handle_release(mine_metal_handle a0, char * a1, size_t a2);
int mine_metal_handle_release(mine_metal_handle a0, char * a1, size_t a2) { return mine_host_metal_handle_release(a0,a1,a2); }
extern int mine_host_metal_function_metrics(mine_metal_handle h,mine_metal_compile_metrics *m,char *d,size_t c);
int mine_metal_function_metrics(mine_metal_handle h,mine_metal_compile_metrics *m,char *d,size_t c) {return mine_host_metal_function_metrics(h,m,d,c);}

extern int mine_host_metal_render_pipeline_create(mine_metal_handle,mine_metal_handle,const mine_metal_render_options*,const mine_metal_vertex_attribute*,mine_metal_handle*,char*,size_t);
int mine_metal_render_pipeline_create(mine_metal_handle a,mine_metal_handle b,const mine_metal_render_options*c,const mine_metal_vertex_attribute*d,mine_metal_handle*e,char*f,size_t g){return mine_host_metal_render_pipeline_create(a,b,c,d,e,f,g);}
extern int mine_host_metal_buffer_create(mine_metal_handle,uint64_t,uint32_t,mine_metal_handle*,char*,size_t);
int mine_metal_buffer_create(mine_metal_handle a,uint64_t b,uint32_t c,mine_metal_handle*d,char*e,size_t f){return mine_host_metal_buffer_create(a,b,c,d,e,f);}
extern void* mine_host_metal_buffer_contents(mine_metal_handle,char*,size_t);
void* mine_metal_buffer_contents(mine_metal_handle a,char*b,size_t c){return mine_host_metal_buffer_contents(a,b,c);}
extern int mine_host_metal_command_create(mine_metal_handle,uint32_t,uint32_t,const mine_metal_pass_options*,mine_metal_handle*,char*,size_t);
int mine_metal_command_create(mine_metal_handle a,uint32_t b,uint32_t c,const mine_metal_pass_options*d,mine_metal_handle*e,char*f,size_t g){return mine_host_metal_command_create(a,b,c,d,e,f,g);}
extern int mine_host_metal_encoder_draw(mine_metal_handle,mine_metal_handle,mine_metal_handle,uint64_t,const void*,size_t,uint32_t,uint32_t,char*,size_t);
int mine_metal_encoder_draw(mine_metal_handle a,mine_metal_handle b,mine_metal_handle c,uint64_t d,const void*e,size_t f,uint32_t g,uint32_t h,char*i,size_t j){return mine_host_metal_encoder_draw(a,b,c,d,e,f,g,h,i,j);}
extern int mine_host_metal_command_commit(mine_metal_handle,char*,size_t);
int mine_metal_command_commit(mine_metal_handle a,char*b,size_t c){return mine_host_metal_command_commit(a,b,c);}
extern int mine_host_metal_command_finish(mine_metal_handle,uint64_t,char*,size_t);
int mine_metal_command_finish(mine_metal_handle a,uint64_t b,char*c,size_t d){return mine_host_metal_command_finish(a,b,c,d);}
extern int mine_host_metal_command_readback(mine_metal_handle,void*,size_t,uint64_t,char*,size_t);
int mine_metal_command_readback(mine_metal_handle a,void*b,size_t c,uint64_t d,char*e,size_t f){return mine_host_metal_command_readback(a,b,c,d,e,f);}
extern int mine_host_metal_command_state(mine_metal_handle,char*,size_t);
int mine_metal_command_state(mine_metal_handle a,char*b,size_t c){return mine_host_metal_command_state(a,b,c);}
