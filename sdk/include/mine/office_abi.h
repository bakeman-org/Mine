/* SPDX-License-Identifier: MIT */
#pragma once
#include <stddef.h>

enum {
    MINE_OFFICE_WORD = 1,
    MINE_OFFICE_SHEET = 2,
    MINE_OFFICE_SLIDES = 3,
    MINE_OFFICE_MAX_BYTES = 64 * 1024 * 1024,
    MINE_OFFICE_MAX_TEXT_BYTES = 2 * 1024 * 1024,
};

#ifdef __cplusplus
extern "C" {
#endif
/* The source remains caller-owned. The returned descriptor contains UTF-8. */
int mine_office_text(int source, int kind, size_t limit, size_t *length);
#ifdef __cplusplus
}
#endif
