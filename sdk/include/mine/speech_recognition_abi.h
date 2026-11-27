/* SPDX-License-Identifier: MIT */
#pragma once
#include <stdint.h>

enum {
    MINE_ASR_OK, MINE_ASR_DONE, MINE_ASR_UNAVAILABLE, MINE_ASR_INVALID_AUDIO,
    MINE_ASR_NO_SPEECH, MINE_ASR_FAILED,
};

/* The final packet contains consecutive word headers and their UTF-8 bytes.
 * The result callback reads from guest-owned memory filled by copy_result. */
struct mine_asr_word {
    double timestamp, duration;
    float confidence;
    uint32_t length;
};

#ifdef __cplusplus
extern "C" {
#endif
int32_t mine_host_asr_available(void);
int32_t mine_host_asr_open(int32_t fd, uint64_t *token);
int32_t mine_host_asr_step(uint64_t token, uint64_t *length);
int32_t mine_host_asr_copy_result(uint64_t token, void *bytes, uint64_t length);
void mine_host_asr_close(uint64_t token);
#ifdef __cplusplus
}
#endif
