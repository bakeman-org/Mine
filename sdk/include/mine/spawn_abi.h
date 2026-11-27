/* SPDX-License-Identifier: MIT -- private Darwin-to-host process spawn ABI. */
#pragma once
#include <stddef.h>
#include <stdint.h>

enum {
    MINE_SPAWN_RESETIDS = 0x0001,
    MINE_SPAWN_SETPGROUP = 0x0002,
    MINE_SPAWN_SETSIGDEF = 0x0004,
    MINE_SPAWN_SETSIGMASK = 0x0008,
    MINE_SPAWN_SETSID = 0x0400,
    MINE_SPAWN_CLOEXEC_DEFAULT = 0x4000
};

enum mine_spawn_action_kind {
    MINE_SPAWN_CLOSE,
    MINE_SPAWN_DUP2,
    MINE_SPAWN_OPEN,
    MINE_SPAWN_INHERIT
};

struct mine_spawn_action {
    int32_t kind, fd, target, flags;
    uint32_t mode;
    const char *path;
};

struct mine_spawn_attributes {
    int32_t process_group;
    uint32_t signal_mask, signal_default;
    int16_t flags;
};

enum {
    MINE_SPAWN_CSM_NOSMT = 0x0002,
    MINE_SPAWN_CSM_TECS = 0x0004,
    MINE_SPAWN_CSM_MASK = MINE_SPAWN_CSM_NOSMT | MINE_SPAWN_CSM_TECS
};

struct mine_spawn_attributes_csm {
    struct mine_spawn_attributes base;
    uint32_t mitigations;
};
