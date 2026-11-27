/* SPDX-License-Identifier: MIT -- decoded sound data, no FFmpeg types in the ABI. */
#pragma once
#include <stdint.h>
#include "sound_layout_abi.h"
#ifdef __cplusplus
extern "C" {
#endif
enum { MINE_SOUND_FILE_OK, MINE_SOUND_FILE_INVALID, MINE_SOUND_FILE_UNSUPPORTED,
       MINE_SOUND_FILE_FAILED, MINE_SOUND_FILE_NOMEM };
struct mine_sound_pcm {
    uint32_t struct_size, sample_rate, channels, reserved;
    uint64_t frame_count;
    const float *samples;
    uintptr_t owner;
};
/* Unmodified 40-byte PCM ABI. sample_rate is the nearest integral label;
 * samples stay on the source timeline. This query is the fractional rate
 * and decoded-frame count used for duration, seek and EOF. */
struct mine_sound_timing {
    uint32_t struct_size,reserved;
    double sample_rate;
    uint64_t frame_count;
};
int mine_sound_file_timing(uintptr_t,struct mine_sound_timing *);
/* Input lives through this synchronous call. Successful samples are owned by
 * owner until release; the caller may copy them into a guest-owned buffer. */
int mine_sound_file_decode(const uint8_t *,uint64_t,struct mine_sound_pcm *);
void mine_sound_file_release(uintptr_t);
/* Query positions in the decoded interleaved order; owner must remain alive. */
int mine_sound_file_layout(uintptr_t, struct mine_sound_layout *);
#ifdef __cplusplus
}
static_assert(sizeof(mine_sound_pcm)==40);
static_assert(sizeof(mine_sound_timing)==24);
#endif
