/* SPDX-License-Identifier: MIT */
#pragma once
#include <stdint.h>
typedef void (*mine_capture_visitor)(void *context, const char *identifier, const char *name);
enum { MINE_CAPTURE_VIDEO = 1, MINE_CAPTURE_AUDIO = 2 };
#ifdef __cplusplus
extern "C" {
#endif
void mine_capture_devices(int kind, mine_capture_visitor visit, void *context);
enum { MINE_CAPTURE_OK=0, MINE_CAPTURE_INVALID, MINE_CAPTURE_IO,
       MINE_CAPTURE_UNSUPPORTED, MINE_CAPTURE_PERMISSION, MINE_CAPTURE_BUSY,
       MINE_CAPTURE_DISCONNECTED, MINE_CAPTURE_MEMORY,
       MINE_CAPTURE_TIMEOUT, MINE_CAPTURE_CANCELLED };
/* Native-endian interleaved PCM. floating_point=0 selects signed 16-bit PCM;
 * floating_point=1 selects IEEE float32. Handles never invoke guest callbacks. */
typedef struct { uint32_t rate, channels, bits, floating_point; } mine_capture_audio_format;
/* Presentation time of the first frame in the CMClock host time domain. */
typedef struct { uint32_t frames, bytes; int64_t pts_nanoseconds; } mine_capture_audio_packet;
int32_t mine_host_capture_audio_info(const char *, mine_capture_audio_format *);
int32_t mine_host_capture_audio_open(const char *, const mine_capture_audio_format *, void **);
int32_t mine_host_capture_audio_read(void *, void *, uint32_t, uint32_t, mine_capture_audio_packet *);
void mine_host_capture_audio_stop(void *);
void mine_host_capture_audio_close(void *);
typedef struct {
    uint32_t native_format, pixel_format, width, height;
    uint32_t min_duration_numerator, min_duration_denominator;
    uint32_t max_duration_numerator, max_duration_denominator;
    uint32_t field, colorspace, ycbcr_encoding, quantization, transfer_function;
} mine_capture_video_format;
typedef void (*mine_capture_format_visitor)(void *, const mine_capture_video_format *);
int32_t mine_host_capture_video_formats(const char *, mine_capture_format_visitor, void *);
int32_t mine_host_capture_video_open(const char *, void **, mine_capture_video_format *);
int32_t mine_host_capture_video_current(void *, mine_capture_video_format *);
void mine_host_capture_video_close(void *);
int32_t mine_host_capture_video_lock(const char *, void **);
int32_t mine_host_capture_video_set_format(void *, const mine_capture_video_format *);
int32_t mine_host_capture_video_set_duration(void *, uint32_t numerator, uint32_t denominator);
/* Packed single-plane V4L2 input. READ dequeues/requeues one frame; a null
 * destination drops that frame. Times are nanoseconds in the CMClock host time domain. */
int32_t mine_host_capture_video_stream_probe(const char *, mine_capture_video_format *);
int32_t mine_host_capture_video_stream_start(const char *, void **, mine_capture_video_format *);
int32_t mine_host_capture_video_stream_read(void *, void *, uint32_t stride, uint64_t capacity, int64_t *pts);
void mine_host_capture_video_stream_close(void *);
int32_t mine_host_capture_authorization(int32_t kind);
#ifdef __cplusplus
}
#ifdef __linux__
namespace mine {
// Host-only split used by the ARM runtime. Waiting never accesses guest memory.
int waitCaptureVideoStream(void *, bool copyFrame, uint32_t stride, uint64_t capacity);
int dequeueCaptureVideoStream(void *, void *, uint32_t stride, uint64_t capacity, int64_t *pts);
}
#endif
#endif
