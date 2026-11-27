/* SPDX-License-Identifier: MIT -- hardware key observer within the guest. */
#pragma once
#include <mine/window_abi.h>
#ifdef __cplusplus
extern "C" {
#endif
/* Main-thread physical input from this application's Wayland surfaces.
 * NULL means the application lost keyboard focus. The event is borrowed. */
typedef void (*mine_appkit_keyboard_observer)(const struct mine_window_event *);
void mine_appkit_set_keyboard_observer(mine_appkit_keyboard_observer);
#ifdef __cplusplus
}
#endif
