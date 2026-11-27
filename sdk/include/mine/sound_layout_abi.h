/* SPDX-License-Identifier: MIT -- named speaker positions, independent of host libraries. */
#pragma once
#include <stdint.h>
#define MINE_SOUND_MAX_CHANNELS 32
/* Standard speaker bits match WAVEFORMATEXTENSIBLE's public channel mask.
 * MONO is the conventional unpositioned single-channel presentation. */
enum {
    MINE_SOUND_POSITION_MONO = 0,
    MINE_SOUND_POSITION_FRONT_LEFT = 1u << 0,
    MINE_SOUND_POSITION_FRONT_RIGHT = 1u << 1,
    MINE_SOUND_POSITION_FRONT_CENTER = 1u << 2,
    MINE_SOUND_POSITION_LFE = 1u << 3,
    MINE_SOUND_POSITION_REAR_LEFT = 1u << 4,
    MINE_SOUND_POSITION_REAR_RIGHT = 1u << 5,
    MINE_SOUND_POSITION_FRONT_LEFT_OF_CENTER = 1u << 6,
    MINE_SOUND_POSITION_FRONT_RIGHT_OF_CENTER = 1u << 7,
    MINE_SOUND_POSITION_REAR_CENTER = 1u << 8,
    MINE_SOUND_POSITION_SIDE_LEFT = 1u << 9,
    MINE_SOUND_POSITION_SIDE_RIGHT = 1u << 10,
    MINE_SOUND_POSITION_TOP_CENTER = 1u << 11,
    MINE_SOUND_POSITION_TOP_FRONT_LEFT = 1u << 12,
    MINE_SOUND_POSITION_TOP_FRONT_CENTER = 1u << 13,
    MINE_SOUND_POSITION_TOP_FRONT_RIGHT = 1u << 14,
    MINE_SOUND_POSITION_TOP_REAR_LEFT = 1u << 15,
    MINE_SOUND_POSITION_TOP_REAR_CENTER = 1u << 16,
    MINE_SOUND_POSITION_TOP_REAR_RIGHT = 1u << 17,
};
struct mine_sound_layout {
    uint32_t struct_size, channels;
    uint32_t positions[MINE_SOUND_MAX_CHANNELS];
};
/* Unspecified PCM uses WAVEFORMATEXTENSIBLE order, with the conventional
 * 4.0/5.0/6.1/7.1 substitutions for those channel counts. */
static inline int mine_sound_default_layout(uint32_t channels, struct mine_sound_layout *layout) {
    if (!layout || !channels || channels > 18) return 0;
    struct mine_sound_layout value = { sizeof(value), channels, {0} };
    static const uint32_t wave[18] = {
        MINE_SOUND_POSITION_FRONT_LEFT, MINE_SOUND_POSITION_FRONT_RIGHT,
        MINE_SOUND_POSITION_FRONT_CENTER, MINE_SOUND_POSITION_LFE,
        MINE_SOUND_POSITION_REAR_LEFT, MINE_SOUND_POSITION_REAR_RIGHT,
        MINE_SOUND_POSITION_FRONT_LEFT_OF_CENTER, MINE_SOUND_POSITION_FRONT_RIGHT_OF_CENTER,
        MINE_SOUND_POSITION_REAR_CENTER, MINE_SOUND_POSITION_SIDE_LEFT,
        MINE_SOUND_POSITION_SIDE_RIGHT, MINE_SOUND_POSITION_TOP_CENTER,
        MINE_SOUND_POSITION_TOP_FRONT_LEFT, MINE_SOUND_POSITION_TOP_FRONT_CENTER,
        MINE_SOUND_POSITION_TOP_FRONT_RIGHT, MINE_SOUND_POSITION_TOP_REAR_LEFT,
        MINE_SOUND_POSITION_TOP_REAR_CENTER, MINE_SOUND_POSITION_TOP_REAR_RIGHT,
    };
    if (channels == 1) value.positions[0] = MINE_SOUND_POSITION_MONO;
    else if (channels == 4) {
        value.positions[0] = MINE_SOUND_POSITION_FRONT_LEFT;
        value.positions[1] = MINE_SOUND_POSITION_FRONT_RIGHT;
        value.positions[2] = MINE_SOUND_POSITION_REAR_LEFT;
        value.positions[3] = MINE_SOUND_POSITION_REAR_RIGHT;
    } else if (channels == 5) {
        value.positions[0] = MINE_SOUND_POSITION_FRONT_LEFT;
        value.positions[1] = MINE_SOUND_POSITION_FRONT_RIGHT;
        value.positions[2] = MINE_SOUND_POSITION_FRONT_CENTER;
        value.positions[3] = MINE_SOUND_POSITION_REAR_LEFT;
        value.positions[4] = MINE_SOUND_POSITION_REAR_RIGHT;
    } else if (channels == 7) {
        value.positions[0] = MINE_SOUND_POSITION_FRONT_LEFT;
        value.positions[1] = MINE_SOUND_POSITION_FRONT_RIGHT;
        value.positions[2] = MINE_SOUND_POSITION_FRONT_CENTER;
        value.positions[3] = MINE_SOUND_POSITION_LFE;
        value.positions[4] = MINE_SOUND_POSITION_REAR_LEFT;
        value.positions[5] = MINE_SOUND_POSITION_REAR_RIGHT;
        value.positions[6] = MINE_SOUND_POSITION_REAR_CENTER;
    } else if (channels == 8) {
        value.positions[0] = MINE_SOUND_POSITION_FRONT_LEFT;
        value.positions[1] = MINE_SOUND_POSITION_FRONT_RIGHT;
        value.positions[2] = MINE_SOUND_POSITION_FRONT_CENTER;
        value.positions[3] = MINE_SOUND_POSITION_LFE;
        value.positions[4] = MINE_SOUND_POSITION_REAR_LEFT;
        value.positions[5] = MINE_SOUND_POSITION_REAR_RIGHT;
        value.positions[6] = MINE_SOUND_POSITION_SIDE_LEFT;
        value.positions[7] = MINE_SOUND_POSITION_SIDE_RIGHT;
    } else {
        uint32_t i;
        for (i = 0; i < channels; i++) value.positions[i] = wave[i];
    }
    *layout = value;
    return 1;
}
#ifdef __cplusplus
static_assert(sizeof(mine_sound_layout) == 136);
#endif
