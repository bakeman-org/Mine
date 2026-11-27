/* SPDX-License-Identifier: MIT */
#ifndef MINE_MBSTATE_T_H
#define MINE_MBSTATE_T_H
typedef union {
    char bytes[128];
    long long alignment;
} __mbstate_t;
typedef __mbstate_t mbstate_t;
#endif
