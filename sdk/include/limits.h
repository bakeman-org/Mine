/* SPDX-License-Identifier: MIT */
#ifndef MINE_LIMITS_H
#define MINE_LIMITS_H
#include_next <limits.h>
#undef MB_LEN_MAX
#define MB_LEN_MAX 6
#define PATH_MAX 1024
#define NAME_MAX 255
#define SSIZE_MAX LONG_MAX
#endif
