/* SPDX-License-Identifier: MIT -- shared OpenType optional ligature controls. */
#ifndef MINE_LIGATURE_FEATURES_H
#define MINE_LIGATURE_FEATURES_H
#include <mine/font_data_abi.h>

static inline void mine_ligature_features(uint32_t level, uint32_t start, uint32_t end,
                                         struct mine_font_feature out[4]) {
    /* Required script shaping (rlig/rclt) retains the font's settings. */
    const uint32_t tags[4] = {0x6c696761, 0x636c6967, 0x646c6967, 0x686c6967};
    for (unsigned i = 0; i < 4; ++i) {
        out[i].tag = tags[i];
        out[i].value = i < 2 ? level != 0 : level == 2;
        out[i].start = start;
        out[i].end = end;
    }
}
#endif
