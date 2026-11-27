/* SPDX-License-Identifier: MIT -- GPU UI targets, separate from guest CGL. */
#pragma once
#include <mine/ui_gpu_abi.h>
#ifdef __cplusplus
extern "C" {
#endif
mine_ui_gpu_handle mine_ui_gpu_window_create(int64_t window,uint32_t logicalWidth,
    uint32_t logicalHeight,uint32_t scale,uint32_t samples);
int mine_ui_gpu_window_resize(mine_ui_gpu_handle,uint32_t logicalWidth,uint32_t logicalHeight,uint32_t scale);
int mine_ui_gpu_window_present(mine_ui_gpu_handle);
int mine_ui_gpu_window_close(mine_ui_gpu_handle,int64_t number);
#ifdef __cplusplus
}
#endif
