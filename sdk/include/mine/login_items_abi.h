/* SPDX-License-Identifier: MIT -- POD snapshot, owned strings freed by paired release. */
#pragma once
#include <stdint.h>
typedef struct mine_login_item {
    char *source_path;
    char *target_path;
    int32_t resolution_error;
    uint32_t flags;
} mine_login_item;

enum { MINE_LOGIN_HIDDEN_KNOWN=1, MINE_LOGIN_HIDDEN=2, MINE_LOGIN_OWNED=4, MINE_LOGIN_BUNDLE=8 };
