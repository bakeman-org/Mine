/* SPDX-License-Identifier: MIT */
#pragma once
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

enum { MINE_FS_EVENT_PATH_CAPACITY = 4096 };
// A path is copied directly into the caller's event record.
struct mine_fs_change {
    uint64_t id;
    uint32_t flags;
    char path[MINE_FS_EVENT_PATH_CAPACITY];
};
void *mine_host_fsevents_open(const char *const *, size_t, uint32_t, int *);
void mine_host_fsevents_close(void *);
int mine_host_fsevents_read(void *, struct mine_fs_change *);
uint64_t mine_host_fsevents_id(int advance);

#ifdef __cplusplus
}
#endif
