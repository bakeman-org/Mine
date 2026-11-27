/* SPDX-License-Identifier: MIT */
#pragma once
#include <stdint.h>
enum { MINE_BT_FILTER=1, MINE_BT_START=2, MINE_BT_STOP=3, MINE_BT_CONNECT=4, MINE_BT_DISCONNECT=5 };
#ifdef __cplusplus
extern "C" {
#endif
// Returns a NUL-inclusive byte count or a negative errno. Snapshots are UTF-8 JSON.
int mine_bt_snapshot(char *output,uint32_t capacity);
int mine_bt_operation(int operation,const char *path,const char *uuids,int duplicate);
int mine_bt_open_channel(const char *,int,unsigned);
int mine_bt_channel_mtu(int,int);
int mine_bt_service_ports(const char *,const char *,unsigned *);
#ifdef __cplusplus
}
#endif
