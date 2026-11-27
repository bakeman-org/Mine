/* SPDX-License-Identifier: MIT -- fixed host/guest ABI, no FFmpeg types cross it. */
#pragma once
#include <stdint.h>
enum { MINE_DECODE_OK=0, MINE_DECODE_AGAIN=1, MINE_DECODE_END=2,
       MINE_DECODE_INVALID=-1, MINE_DECODE_UNAVAILABLE=-2, MINE_DECODE_FAILED=-3 };
enum { MINE_DECODE_AVC=0x61766331, MINE_DECODE_HEVC=0x68766331, MINE_DECODE_AV1=0x61763031,
       MINE_DECODE_OUTPUT_DEFAULT=0, MINE_DECODE_OUTPUT_GL=1, MINE_DECODE_OUTPUT_METAL=2 };
/* hvcC stores the profile and the two bit depths separately. Main 10 also
 * permits eight-bit samples. Returns the Main or Main 10 profile, or zero. */
static inline uint8_t mine_hevc_420_profile(const uint8_t *config,uint32_t length,
                                           uint8_t *bitDepth) {
    if(!config||length<23||config[0]!=1||(config[1]&0xc0)||(config[16]&3)!=1)return 0;
    const unsigned luma=config[17]&7, chroma=config[18]&7;
    if(luma!=chroma||(luma!=0&&luma!=2))return 0;
    unsigned profile=config[1]&31;
    if(profile!=1&&profile!=2) {
        if(!luma&&(config[2]&0x40))profile=1; // Main compatibility flag.
        else if(config[2]&0x20)profile=2;    // Main 10 compatibility flag.
        else return 0;
    }
    if(profile==1&&luma)return 0;
    if(bitDepth)*bitDepth=8+luma;
    return profile;
}
/* AV1 Codec Configuration Record v1, Main profile with 4:2:0 color. */
static inline int mine_av1_420_config(const uint8_t *config,uint32_t length,uint8_t *bitDepth) {
    if(!config || length<4 || config[0]!=0x81 || (config[1]&0xe0) || (config[2]&0x3c)!=0x0c)
        return 0;
    if(bitDepth)*bitDepth=config[2]&0x40?10:8;
    return 1;
}
typedef struct mine_decode_image {
    uintptr_t frame;
    uint8_t *planes[3];
    uint32_t strides[3], width, height, pixel_format;
    int64_t pts;
    uint64_t token;
} mine_decode_image;
#ifdef __cplusplus
extern "C" {
#endif
int mine_decode_create(const uint8_t *,uint32_t,uint32_t,uint32_t,uintptr_t *);
int mine_decode_create_gl(const uint8_t *,uint32_t,uint32_t,uint32_t,uintptr_t *);
int mine_decode_create_metal(const uint8_t *,uint32_t,uint32_t,uint32_t,uintptr_t *);
/* Conventional ProRes accepts DEFAULT output and no codec configuration. */
int mine_decode_create_video(uint32_t codec,uint32_t output,const uint8_t *,uint32_t,uint32_t,uint32_t,
                             uintptr_t *);
int mine_decode_send(uintptr_t,const uint8_t *,uint32_t,int64_t,int64_t,uint64_t);
int mine_decode_receive(uintptr_t,mine_decode_image *);
/* New opt-in receive leaves planes empty until an explicit CPU map. Old receive is unchanged. */
int mine_decode_receive_surface(uintptr_t,mine_decode_image *);
/* Pack an owned ProRes frame directly into the destination pixel buffer. */
int mine_decode_image_copy_packed(uintptr_t frame,uint32_t pixel_format,void *data,
                                  uint32_t stride,uint64_t capacity);
/* flags bit 0 means read-only. A writable map makes future HW import unavailable. */
int mine_decode_image_map(uintptr_t,mine_decode_image *,uint32_t);
/* Stable eventual CPU strides/shape; no allocation, map or pixel download. */
int mine_decode_image_info(uintptr_t,mine_decode_image *);
int mine_decode_image_hardware(uintptr_t);
uint64_t mine_decode_cpu_maps(void);
void mine_decode_transfer_stats(uint64_t *,uint64_t *,uint64_t *,uint64_t *,uint64_t *);
int mine_decode_drain(uintptr_t);
int mine_decode_output_pending(uintptr_t);
void mine_decode_flush(uintptr_t);
void mine_decode_destroy(uintptr_t);
void mine_decode_image_release(uintptr_t);
int mine_decode_supported(uint32_t);
#ifdef __cplusplus
}
#endif
