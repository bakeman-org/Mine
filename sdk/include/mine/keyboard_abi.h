/* SPDX-License-Identifier: MIT -- actual compositor keymap snapshot; no default layout. */
#pragma once
#include <stdint.h>
#include <stddef.h>
enum { MINE_KEYBOARD_CURRENT=-1,MINE_KEYBOARD_ASCII=-2,
 MINE_KEYBOARD_ASCII_KNOWN=1,MINE_KEYBOARD_ASCII_CAPABLE=2,MINE_KEYBOARD_UNICODE_DATA=4,
 MINE_KEYBOARD_STATEFUL_UNSUPPORTED=8,MINE_KEYBOARD_UNKNOWN_TYPE=255 };
struct mine_keyboard_snapshot {uint64_t generation;uint32_t version,group,groups,flags,name_bytes,data_bytes;};
/* Returns complete size, zero for unavailable. Short buffers receive no bytes.
 * Payload: exact UTF-8 layout name, then a Unicode uchr resource when available.
 * MINE_KEYBOARD_STATEFUL_UNSUPPORTED marks omitted compose transitions. */
#ifdef __cplusplus
extern "C" {
#endif
size_t mine_host_window_keyboard_snapshot(int32_t group,void *out,size_t capacity);
#ifdef __cplusplus
}
#endif
