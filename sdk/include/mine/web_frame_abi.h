/* SPDX-License-Identifier: MIT -- opaque host browser images; no Linux FD crosses the guest ABI. */
#pragma once
#include <stdint.h>
#include "ui_gpu_abi.h"
#define MINE_WEB_FRAME_MAGIC 0x57464231u
#define MINE_WEB_FRAME_HAS_FENCE 1u
struct mine_web_frame_wire {
    uint32_t magic,struct_size;
    uint64_t serial;
    uint32_t width,height,css_width,css_height,fourcc,planes;
    uint64_t modifier;
    uint32_t offsets[4],strides[4];
    uint32_t render_major,render_minor,flags,reserved;
};
struct mine_web_frame {
    uint64_t token;
    uint32_t width,height,css_width,css_height;
};
struct mine_web_frame_draw {
    uint64_t token,renderer;
    struct mine_ui_gpu_state state;
    struct mine_ui_gpu_rect source,destination;
    uint32_t flip_y,linear;
};
#ifdef __cplusplus
extern "C" {
#endif
int mine_web_frame_receive(int socket,struct mine_web_frame *);
int mine_web_frame_retain(uint64_t token);
void mine_web_frame_release(uint64_t token);
int mine_web_frame_draw(const struct mine_web_frame_draw *);
#ifdef __cplusplus
}
#endif

#ifdef __cplusplus
static_assert(sizeof(mine_web_frame_wire)==96);
static_assert(sizeof(mine_web_frame)==24);
static_assert(sizeof(struct mine_web_frame_draw)==168);
#endif
