/* SPDX-License-Identifier: MIT -- fixed Native/Guest ABI, no codec structs. */
#pragma once
#include <stddef.h>
#include <stdint.h>
#include "hdr10_abi.h"
enum { MINE_ENCODE_OK=0, MINE_ENCODE_AGAIN=1, MINE_ENCODE_END=2,
       MINE_ENCODE_INVALID=-1, MINE_ENCODE_UNAVAILABLE=-2,
       MINE_ENCODE_FAILED=-3, MINE_ENCODE_UNSUPPORTED=-4 };
enum { MINE_ENCODE_REALTIME=1, MINE_ENCODE_PREFER_SPEED=2, MINE_ENCODE_FORCE_KEY=1,
       MINE_ENCODE_INPUT_METAL_SURFACE=2,
       MINE_ENCODE_INPUT_SHARED_HOST=4,
       MINE_ENCODE_PACKET_KEY=1, MINE_ENCODE_PACKET_DISPOSABLE=2,
       MINE_ENCODE_BACKEND_NONE=0, MINE_ENCODE_BACKEND_VAAPI=1,
       MINE_ENCODE_BACKEND_NVENC=2, MINE_ENCODE_BACKEND_PRORES=3 };
enum { MINE_ENCODE_AVC1=0x61766331, MINE_ENCODE_HVC1=0x68766331,
       MINE_ENCODE_HEVC_VAAPI=4, MINE_ENCODE_HEVC_NVENC=8, MINE_ENCODE_PRORES_SOFTWARE=16,
       MINE_ENCODE_HEVC_MAIN=1, MINE_ENCODE_HEVC_MAIN10=2 };
typedef struct mine_encode_config {
    uint32_t size,codec,width,height,pixel_format,flags,profile,level;
    uint32_t gop,bframes,quality_qp,entropy,color_primaries,color_transfer,color_matrix,color_range;
    uint64_t bitrate,max_rate;
    uint32_t buffer_bits,fps_num,fps_den,preferred_backend;
    uint32_t par_num,par_den;
    uint32_t max_h264_slice_bytes;
    uint32_t reserved;
    mine_hdr10_metadata hdr10;
} mine_encode_config;
enum { MINE_ENCODE_CONFIG_PRE_SLICE=offsetof(mine_encode_config,max_h264_slice_bytes),
       MINE_ENCODE_CONFIG_PRE_HDR10=offsetof(mine_encode_config,hdr10) };
typedef struct mine_encode_input {
    /* A decode frame by default, or a retained Metal producer command when
       MINE_ENCODE_INPUT_METAL_SURFACE is set. Borrowed for the duration of send. */
    uintptr_t gpu_frame;
    const uint8_t *planes[2];
    uint32_t strides[2];
    int64_t pts,duration;
    uint64_t token;
    /* Size of the page-aligned allocation behind planes[0] for SHARED_HOST. */
    uint32_t flags,allocation_size;
} mine_encode_input;
typedef struct mine_encode_packet {
    uintptr_t handle;
    /* AVC uses an avcC record. HEVC uses 4-byte big-endian lengths followed
       by the encoder's VPS, SPS and PPS for CoreMedia's hvcC builder.
       ProRes carries its complete frame configuration inside the packet. */
    const uint8_t *data,*avcc;
    uint32_t size,avcc_size,flags,reserved;
    int64_t pts,dts,duration;
    uint64_t token;
} mine_encode_packet;
typedef struct mine_encode_state {
    uint32_t size,backend,opened,draining;
    uint64_t accepted,packets,cpu_frames,gpu_frames,uploads,conversions,shared_host_frames;
} mine_encode_state;
#ifdef __cplusplus
extern "C" {
#endif
int mine_encode_create(const mine_encode_config *,uintptr_t *);
uint32_t mine_encode_register(void);
int mine_encode_prepare(uintptr_t);
int mine_encode_send(uintptr_t,const mine_encode_input *);
int mine_encode_receive(uintptr_t,mine_encode_packet *);
int mine_encode_complete(uintptr_t);
int mine_encode_query(uintptr_t,mine_encode_state *);
void mine_encode_destroy(uintptr_t);
void mine_encode_packet_release(uintptr_t);
#ifdef __cplusplus
}
#endif
