/* SPDX-License-Identifier: MIT */
#pragma once
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
enum { MINE_DISTRIBUTED_PACKET_MAX = 65536 };
uintptr_t mine_distributed_open(void);
int mine_distributed_fd(uintptr_t endpoint);
int mine_distributed_send(uintptr_t endpoint, const void *bytes, size_t length);
/* Negative when the socket has been drained, zero for a discarded packet. */
int mine_distributed_receive(uintptr_t endpoint, void *bytes, size_t capacity);
void mine_distributed_close(uintptr_t endpoint);
#ifdef __cplusplus
}
#endif
