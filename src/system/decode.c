/* SPDX-License-Identifier: MIT */
#include <mine/decode_abi.h>
extern int mine_host_decode_create_gl(const uint8_t *,uint32_t,uint32_t,uint32_t,uintptr_t *);
extern int mine_host_decode_create_metal(const uint8_t *,uint32_t,uint32_t,uint32_t,uintptr_t *);
extern int mine_host_decode_create(const uint8_t *,uint32_t,uint32_t,uint32_t,uintptr_t *);
extern int mine_host_decode_create_video(uint32_t,uint32_t,const uint8_t *,uint32_t,uint32_t,uint32_t,uintptr_t *);
extern int mine_host_decode_send(uintptr_t,const uint8_t *,uint32_t,int64_t,int64_t,uint64_t);
extern int mine_host_decode_receive(uintptr_t,mine_decode_image *);
extern int mine_host_decode_drain(uintptr_t);
extern int mine_host_decode_output_pending(uintptr_t);
extern void mine_host_decode_flush(uintptr_t);
extern void mine_host_decode_destroy(uintptr_t);
extern void mine_host_decode_image_release(uintptr_t);
extern int mine_host_decode_supported(uint32_t);
int mine_decode_create(const uint8_t *p,uint32_t n,uint32_t w,uint32_t h,uintptr_t *s){return mine_host_decode_create(p,n,w,h,s);}
int mine_decode_create_gl(const uint8_t *p,uint32_t n,uint32_t w,uint32_t h,uintptr_t *s){return mine_host_decode_create_gl(p,n,w,h,s);}
int mine_decode_create_metal(const uint8_t *p,uint32_t n,uint32_t w,uint32_t h,uintptr_t *s){return mine_host_decode_create_metal(p,n,w,h,s);}
int mine_decode_create_video(uint32_t c,uint32_t o,const uint8_t *p,uint32_t n,uint32_t w,uint32_t h,uintptr_t *s){return mine_host_decode_create_video(c,o,p,n,w,h,s);}
int mine_decode_send(uintptr_t s,const uint8_t *p,uint32_t n,int64_t pts,int64_t dts,uint64_t t){return mine_host_decode_send(s,p,n,pts,dts,t);}
int mine_decode_receive(uintptr_t s,mine_decode_image *i){return mine_host_decode_receive(s,i);}
int mine_decode_drain(uintptr_t s){return mine_host_decode_drain(s);}
int mine_decode_output_pending(uintptr_t s){return mine_host_decode_output_pending(s);}
void mine_decode_flush(uintptr_t s){mine_host_decode_flush(s);}
void mine_decode_destroy(uintptr_t s){mine_host_decode_destroy(s);}
void mine_decode_image_release(uintptr_t f){mine_host_decode_image_release(f);}
int mine_decode_supported(uint32_t c){return mine_host_decode_supported(c);}

extern int mine_host_decode_receive_surface(uintptr_t,mine_decode_image *);
extern int mine_host_decode_image_copy_packed(uintptr_t,uint32_t,void *,uint32_t,uint64_t);
extern int mine_host_decode_image_map(uintptr_t,mine_decode_image *,uint32_t);
extern int mine_host_decode_image_hardware(uintptr_t);
extern void mine_host_decode_transfer_stats(uint64_t *,uint64_t *,uint64_t *,uint64_t *,uint64_t *);
int mine_decode_receive_surface(uintptr_t s,mine_decode_image *i){return mine_host_decode_receive_surface(s,i);}
int mine_decode_image_copy_packed(uintptr_t f,uint32_t format,void *data,uint32_t stride,uint64_t capacity) {
    return mine_host_decode_image_copy_packed(f,format,data,stride,capacity);
}
int mine_decode_image_map(uintptr_t f,mine_decode_image *i,uint32_t flags){return mine_host_decode_image_map(f,i,flags);}
int mine_decode_image_hardware(uintptr_t f){return mine_host_decode_image_hardware(f);}
void mine_decode_transfer_stats(uint64_t *a,uint64_t *b,uint64_t *c,uint64_t *d,uint64_t *e){mine_host_decode_transfer_stats(a,b,c,d,e);}

extern uint64_t mine_host_decode_cpu_maps(void);
uint64_t mine_decode_cpu_maps(void){return mine_host_decode_cpu_maps();}

extern int mine_host_decode_image_info(uintptr_t,mine_decode_image *);
int mine_decode_image_info(uintptr_t f,mine_decode_image *i){return mine_host_decode_image_info(f,i);}
