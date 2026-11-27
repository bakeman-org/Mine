/* SPDX-License-Identifier: MIT */
#include <mine/gamepad.h>
extern int mine_host_gamepads(mine_gamepad_info *,uint32_t);
extern int mine_host_gamepad_state_read(const mine_gamepad_info *,mine_gamepad_state *);
int mine_gamepads(mine_gamepad_info *v,uint32_t n){return mine_host_gamepads(v,n);}
int mine_gamepad_state_read(const mine_gamepad_info *device,mine_gamepad_state *s){return mine_host_gamepad_state_read(device,s);}
