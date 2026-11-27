/* SPDX-License-Identifier: MIT -- ProRes MOV sample entry and profile mapping. */
#pragma once
#include <stdint.h>

enum {
    MINE_PRORES_PROXY = 0x6170636f, /* apco */
    MINE_PRORES_LT    = 0x61706373, /* apcs */
    MINE_PRORES_422   = 0x6170636e, /* apcn */
    MINE_PRORES_HQ    = 0x61706368, /* apch */
    MINE_PRORES_4444  = 0x61703468, /* ap4h */
    MINE_PRORES_XQ    = 0x61703478  /* ap4x */
};

static inline int mine_prores_profile(uint32_t codec) {
    switch (codec) {
    case MINE_PRORES_PROXY: return 0;
    case MINE_PRORES_LT: return 1;
    case MINE_PRORES_422: return 2;
    case MINE_PRORES_HQ: return 3;
    case MINE_PRORES_4444: return 4;
    case MINE_PRORES_XQ: return 5;
    default: return -1;
    }
}
