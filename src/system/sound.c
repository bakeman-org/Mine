/* SPDX-License-Identifier: MIT */
#include <mine/sound_abi.h>
extern int mine_host_sound_default(uint32_t *);
extern int mine_host_sound_volume(uint32_t, uint32_t, float *, int);
extern int mine_host_sound_devices(uint32_t *, uint32_t *);
extern int mine_host_sound_info(uint32_t, mine_sound_device_info *);
extern int mine_host_sound_open(uint32_t, uint32_t, uint32_t, uintptr_t *);
extern int mine_host_sound_write(uintptr_t, const void *, uint32_t);
extern int mine_host_sound_latency(uintptr_t, uint64_t *);
extern void mine_host_sound_cancel(uintptr_t);
extern void mine_host_sound_close(uintptr_t);
int mine_sound_default(uint32_t *d) {
    return mine_host_sound_default(d);
}
int mine_sound_volume(uint32_t d, uint32_t c, float *v, int set) {
    return mine_host_sound_volume(d, c, v, set);
}
int mine_sound_devices(uint32_t *d, uint32_t *n) { return mine_host_sound_devices(d, n); }
int mine_sound_info(uint32_t d, mine_sound_device_info *i) { return mine_host_sound_info(d, i); }
int mine_sound_open(uint32_t d, uint32_t r, uint32_t c, uintptr_t *s) {
    return mine_host_sound_open(d, r, c, s);
}
extern int mine_host_sound_open_routed(uint32_t, uint32_t, uint32_t, uintptr_t *);
int mine_sound_open_routed(uint32_t d, uint32_t r, uint32_t c, uintptr_t *s) {
    return mine_host_sound_open_routed(d, r, c, s);
}
int mine_sound_write(uintptr_t s, const void *p, uint32_t n) { return mine_host_sound_write(s,p,n); }
int mine_sound_latency(uintptr_t s, uint64_t *t) { return mine_host_sound_latency(s,t); }
void mine_sound_cancel(uintptr_t s) { mine_host_sound_cancel(s); }
void mine_sound_close(uintptr_t s) { mine_host_sound_close(s); }

extern int mine_host_sound_write_partial(uintptr_t,const void *,uint32_t,uint32_t *);
extern void mine_host_sound_interrupt(uintptr_t);
extern int mine_host_sound_control(uintptr_t,uint32_t,double,uint64_t *);
int mine_sound_write_partial(uintptr_t s,const void *p,uint32_t n,uint32_t *a) { return mine_host_sound_write_partial(s,p,n,a); }
void mine_sound_interrupt(uintptr_t s) { mine_host_sound_interrupt(s); }
int mine_sound_control(uintptr_t s,uint32_t op,double v,uint64_t *r) { return mine_host_sound_control(s,op,v,r); }

#include <mine/sound_file_abi.h>
extern int mine_host_sound_file_decode(const uint8_t *,uint64_t,struct mine_sound_pcm *);
extern void mine_host_sound_file_release(uintptr_t);
int mine_sound_file_decode(const uint8_t *p,uint64_t n,struct mine_sound_pcm *o) { return mine_host_sound_file_decode(p,n,o); }
void mine_sound_file_release(uintptr_t p) { mine_host_sound_file_release(p); }

extern int mine_host_sound_device_uid(uint32_t,char *,uint32_t *);
extern int mine_host_sound_device_for_uid(const char *,uint32_t *);
extern int mine_host_sound_move(uintptr_t,const char *);
int mine_sound_device_uid(uint32_t d,char *p,uint32_t *n) { return mine_host_sound_device_uid(d,p,n); }
int mine_sound_device_for_uid(const char *u,uint32_t *d) { return mine_host_sound_device_for_uid(u,d); }
int mine_sound_move(uintptr_t s,const char *u) { return mine_host_sound_move(s,u); }

extern int mine_host_sound_file_layout(uintptr_t,struct mine_sound_layout *);
extern int mine_host_sound_open_layout(uint32_t,uint32_t,const struct mine_sound_layout *,uintptr_t *);
int mine_sound_file_layout(uintptr_t owner,struct mine_sound_layout *layout) {
    return mine_host_sound_file_layout(owner,layout);
}
int mine_sound_open_layout(uint32_t device,uint32_t rate,const struct mine_sound_layout *layout,uintptr_t *stream) {
    return mine_host_sound_open_layout(device,rate,layout,stream);
}
extern int mine_host_sound_open_playback(uint32_t,double,const struct mine_sound_layout *,uint32_t,uintptr_t *);
int mine_sound_open_playback(uint32_t device,double rate,const struct mine_sound_layout *layout,uint32_t routed,uintptr_t *stream) {
    return mine_host_sound_open_playback(device,rate,layout,routed,stream);
}
extern int mine_host_sound_open_playback_uid(const char *,double,const struct mine_sound_layout *,uint32_t,uintptr_t *);
int mine_sound_open_playback_uid(const char *uid,double rate,const struct mine_sound_layout *layout,uint32_t routed,uintptr_t *stream) {
    return mine_host_sound_open_playback_uid(uid,rate,layout,routed,stream);
}

extern int mine_host_sound_file_timing(uintptr_t,struct mine_sound_timing *);
int mine_sound_file_timing(uintptr_t owner,struct mine_sound_timing *timing) {
    return mine_host_sound_file_timing(owner,timing);
}
