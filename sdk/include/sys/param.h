/* SPDX-License-Identifier: MIT */
#ifndef MINE_SYS_PARAM_H
#define MINE_SYS_PARAM_H
#include <limits.h>
#include <sys/types.h>
#define MAXPATHLEN PATH_MAX
#define NBBY 8
#define powerof2(value) ((((value) - 1) & (value)) == 0)
#define MIN(a, b) ((a) < (b) ? (a) : (b))
#define MAX(a, b) ((a) > (b) ? (a) : (b))
#define LITTLE_ENDIAN 1234
#define BIG_ENDIAN 4321
#define BYTE_ORDER LITTLE_ENDIAN
#define howmany(x, y) (((x) + ((y) - 1)) / (y))
#endif
