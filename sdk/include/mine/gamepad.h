/* SPDX-License-Identifier: MIT */
#pragma once
#include <stdint.h>
typedef struct { uint64_t device,inode;uint32_t event;char name[128]; } mine_gamepad_info;
typedef struct { float axis[6];uint32_t buttons; } mine_gamepad_state;
#ifdef __cplusplus
extern "C" {
#endif
int mine_gamepads(mine_gamepad_info *,uint32_t);
int mine_gamepad_state_read(const mine_gamepad_info *,mine_gamepad_state *);
#ifdef __cplusplus
}
#endif
