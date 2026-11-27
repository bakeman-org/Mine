/* SPDX-License-Identifier: MIT */
#ifndef MINE_NLIST_H
#define MINE_NLIST_H
#include <stdint.h>
struct nlist_64 {
    union {
        uint32_t n_strx;
    } n_un;
    uint8_t n_type, n_sect;
    uint16_t n_desc;
    uint64_t n_value;
};
#define N_STAB 0xe0
#define N_TYPE 0x0e
#define N_EXT 0x01
#define N_UNDF 0x00
#define N_SECT 0x0e
#endif
