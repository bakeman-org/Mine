/* SPDX-License-Identifier: MIT */
#pragma once
#include <stdint.h>

enum { MINE_HDR10_MASTERING=1, MINE_HDR10_CONTENT_LIGHT=2 };

typedef struct mine_hdr10_metadata {
    uint32_t flags;
    /* HEVC SEI/ISO BMFF payloads. Primaries are G, B, R in wire order. */
    uint8_t mastering[24];
    uint8_t light[4];
} mine_hdr10_metadata;

static inline uint16_t mine_hdr10_be16(const uint8_t *p) {
    return ((uint16_t)p[0]<<8)|p[1];
}

static inline uint32_t mine_hdr10_be32(const uint8_t *p) {
    return ((uint32_t)mine_hdr10_be16(p)<<16)|mine_hdr10_be16(p+2);
}

static inline int mine_hdr10_valid(const mine_hdr10_metadata *value) {
    if (value->flags&~(MINE_HDR10_MASTERING|MINE_HDR10_CONTENT_LIGHT))return 0;
    if (value->flags&MINE_HDR10_MASTERING) {
        for (unsigned i=0;i<16;i+=2)
            if (mine_hdr10_be16(value->mastering+i)>50000)return 0;
        uint32_t maximum=mine_hdr10_be32(value->mastering+16);
        uint32_t minimum=mine_hdr10_be32(value->mastering+20);
        if (!maximum || maximum>INT32_MAX || minimum>maximum)return 0;
    }
    return 1;
}
