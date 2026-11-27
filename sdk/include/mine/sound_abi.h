/* SPDX-License-Identifier: MIT */
#pragma once
#include <stdint.h>
#include "sound_layout_abi.h"
#include <stddef.h>
#ifdef __cplusplus
extern "C" {
#endif
enum {
    MINE_SOUND_OK,
    MINE_SOUND_OFFLINE,
    MINE_SOUND_UNKNOWN_DEVICE,
    MINE_SOUND_UNKNOWN_CHANNEL,
    MINE_SOUND_FAILED,
    MINE_SOUND_INTERRUPTED
};
int mine_sound_default(uint32_t *device);
int mine_sound_volume(uint32_t device, uint32_t channel, float *value, int set);
typedef struct mine_sound_device_info {
    uint32_t channels, sample_rate, latency_frames, data_source;
    char name[256];
} mine_sound_device_info;
int mine_sound_devices(uint32_t *devices, uint32_t *count);
int mine_sound_info(uint32_t device, mine_sound_device_info *info);
/* Opaque host streams accept interleaved native-endian float PCM.  The caller
 * supplies samples on its own thread; host code never calls a guest callback. */
int mine_sound_open(uint32_t device, uint32_t rate, uint32_t channels, uintptr_t *stream);
int mine_sound_open_layout(uint32_t device, uint32_t rate,
                           const struct mine_sound_layout *, uintptr_t *stream);
/* Fractional source Hz. Pulse's sample spec and buffer attributes use the
 * rounded integral rate; timing stays on this rate. Fails if Pulse cannot
 * represent that rate. Non-zero routed_channels selects the pre-routed path. */
int mine_sound_open_playback(uint32_t device, double rate,
                             const struct mine_sound_layout *layout,
                             uint32_t routed_channels, uintptr_t *stream);
/* Resolve the output on the stream's own Pulse connection. NULL selects the
 * current default device. */
int mine_sound_open_playback_uid(const char *device_uid, double rate,
                                const struct mine_sound_layout *layout,
                                uint32_t routed_channels, uintptr_t *stream);
/* Positional output channels use the selected sink's actual channel order.
 * The writer has already applied its source-to-output routing. No remix. */
int mine_sound_open_routed(uint32_t device, uint32_t rate, uint32_t channels,
                           uintptr_t *stream);
int mine_sound_write(uintptr_t stream, const void *samples, uint32_t bytes);
int mine_sound_latency(uintptr_t stream, uint64_t *microseconds);
/* Interrupt an active write without touching its Pulse context/stream. The
 * handle remains alive until its writer has joined; cancelled handles are not
 * reusable and must then be closed. */
void mine_sound_cancel(uintptr_t stream);
void mine_sound_close(uintptr_t stream);
/* NSSound controls run on the stream's single writer. Only interrupt/cancel
 * may be called concurrently; close still requires that writer to finish. */
enum { MINE_SOUND_ACK_INTERRUPT, MINE_SOUND_CORK, MINE_SOUND_FLUSH,
       MINE_SOUND_DRAIN, MINE_SOUND_STREAM_VOLUME, MINE_SOUND_TIMING,
       /* Wait for output space before invoking an AudioUnit render callback.
        * value is the maximum slice in frames, result is the writable slice. */
       MINE_SOUND_RENDER_WINDOW };
int mine_sound_write_partial(uintptr_t stream, const void *samples, uint32_t bytes,
                             uint32_t *accepted);
void mine_sound_interrupt(uintptr_t stream);
int mine_sound_control(uintptr_t stream, uint32_t operation, double value, uint64_t *result);
/* Stable opaque UID is qualified by actual Pulse endpoint and sink name.
 * bytes includes NUL; NULL output queries size, short output is untouched. */
int mine_sound_device_uid(uint32_t device,char *output,uint32_t *bytes);
int mine_sound_device_for_uid(const char *uid,uint32_t *device);
int mine_sound_move(uintptr_t stream,const char *uid);


#ifdef __cplusplus
}
#endif
