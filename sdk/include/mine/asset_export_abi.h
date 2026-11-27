/* SPDX-License-Identifier: MIT -- compressed-media export bridge. */
#pragma once
#include <stdint.h>
#include "hdr10_abi.h"
typedef struct mine_decode_image mine_decode_image;
enum {
    MINE_EXPORT_MOV=1, MINE_EXPORT_MP4=2, MINE_EXPORT_M4A=4, MINE_EXPORT_WAVE=8,
    MINE_EXPORT_OPTIMIZE_NETWORK=1,
    MINE_EXPORT_REALTIME_AUDIO_LEADIN=2, /* writer only */
    MINE_EXPORT_OK=0, MINE_EXPORT_END=1, MINE_EXPORT_INVALID=2,
    MINE_EXPORT_IO=3, MINE_EXPORT_UNSUPPORTED=4, MINE_EXPORT_MEMORY=5,
    MINE_EXPORT_PCM_S16LE=1, MINE_EXPORT_PCM_F32LE=2
};
typedef struct mine_asset_video_region {
    uintptr_t frame;
    int32_t sx,sy,dx,dy;
    uint32_t sw,sh,dw,dh;
} mine_asset_video_region;
typedef struct {
    /* Decoder configuration atom payload: avcC for AVC, hvcC for HEVC, empty for ProRes. */
    const uint8_t *avcc;
    uint32_t avcc_size,width,height,time_scale;
    uint32_t frame_rate_numerator,frame_rate_denominator;
    double transform[6];
} mine_asset_writer_video;
typedef struct {
    /* Packed BGRA/y416 uses the first pointer and stride only. */
    const uint8_t *luma,*chroma;
    uint32_t luma_stride,chroma_stride,width,height;
    int64_t pts,duration;
} mine_asset_writer_prores_frame;
#ifdef __cplusplus
extern "C" {
#endif
int32_t mine_host_asset_export_gpu_region(void **owner,uint32_t width,uint32_t height,const mine_asset_video_region *,mine_decode_image *);
void mine_host_asset_export_gpu_close(void *owner);
uint64_t mine_host_asset_export_gpu_frames(void);
uint64_t mine_host_asset_export_gpu_direct_frames(void);
int32_t mine_host_asset_export_bgra_nv12(const uint8_t *bgra,uint32_t inputStride,uint8_t *y,uint32_t yStride,uint8_t *uv,uint32_t uvStride,uint32_t width,uint32_t height);
uint32_t mine_host_asset_export_types(int32_t input);
int32_t mine_host_asset_export_open(int32_t input,int32_t output,uint32_t type,uint32_t flags,void **owner);
int32_t mine_host_asset_export_step(void *owner,float *progress);
void mine_host_asset_export_close(void *owner);
int32_t mine_host_asset_export_writer_open(int32_t fd,uint32_t type,uint32_t flags,void **owner);
/* QuickTime only. Configure before adding tracks. Zero interval disables
 * fragments, and zero initial_interval selects the regular interval. */
int32_t mine_host_asset_export_writer_fragment(void *owner,int64_t interval_us,int64_t initial_interval_us);
int32_t mine_host_asset_export_writer_text_metadata(void *owner,const char *key,const char *value);
int32_t mine_host_asset_export_writer_video(void *owner,const mine_asset_writer_video *video);
int32_t mine_host_asset_export_writer_video_codec(void *owner,const mine_asset_writer_video *video,uint32_t codec);
/* CICP bytes, low to high: primaries, transfer function, matrix, and range (0/1/2). */
int32_t mine_host_asset_export_writer_video_color(void *owner,const mine_asset_writer_video *video,uint32_t codec,uint32_t color);
int32_t mine_host_asset_export_writer_video_hdr10(void *owner,const mine_asset_writer_video *video,uint32_t codec,uint32_t color,const mine_hdr10_metadata *hdr);
int32_t mine_host_asset_export_writer_prores(void *owner,const mine_asset_writer_video *video,uint32_t codec,uint32_t color);
int32_t mine_host_asset_export_writer_prores_frame(void *owner,const mine_asset_writer_prores_frame *frame);
int32_t mine_host_asset_export_writer_prores_frame_for_format(void *owner,const mine_asset_writer_prores_frame *frame,uint32_t pixel_format);
int32_t mine_host_asset_export_writer_audio(void *owner,uint32_t rate,uint32_t channels,uint32_t expects_video);
uint32_t mine_host_asset_export_aac_available(void);
int32_t mine_host_asset_export_writer_aac(void *owner,uint32_t rate,uint32_t channels,uint32_t bitrate,uint32_t expects_video);
int32_t mine_host_asset_export_writer_pcm(void *owner,const uint8_t *data,uint32_t frames,int64_t start_sample);
int32_t mine_host_asset_export_writer_pcm_interleaved(void *owner,const uint8_t *data,uint32_t frames,int64_t start_sample,uint32_t format);
int32_t mine_host_asset_export_writer_text_track(void *owner,uint32_t time_scale,uint32_t wait_for_other_tracks);
int32_t mine_host_asset_export_writer_text_sample(void *owner,const uint8_t *data,uint32_t length,int64_t pts,int64_t duration);
int32_t mine_host_asset_export_writer_metadata_track(void *owner,uint32_t time_scale,uint32_t wait_for_other_tracks,const uint8_t *description,uint32_t length);
int32_t mine_host_asset_export_writer_metadata_sample(void *owner,const uint8_t *data,uint32_t length,int64_t pts,int64_t duration);
int32_t mine_host_asset_export_writer_append(void *owner,const uint8_t *data,uint64_t length,int64_t pts,int64_t dts,int64_t duration,uint32_t flags);
int32_t mine_host_asset_export_writer_finish(void *owner);
void mine_host_asset_export_writer_close(void *owner);
#ifdef __cplusplus
}
#endif
