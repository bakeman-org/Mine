/* SPDX-License-Identifier: MIT */
#pragma once
#include <stddef.h>
#include <stdint.h>
#include "hdr10_abi.h"

enum {
    MINE_READER_OK = 0,
    MINE_READER_END,
    MINE_READER_INVALID,
    MINE_READER_IO,
    MINE_READER_UNSUPPORTED,
    MINE_READER_MEMORY,
};
typedef struct {
    int64_t value;
    int32_t scale;
    uint32_t valid;
} mine_reader_time;

typedef struct {
    int32_t index;
    int32_t identifier;
    uint32_t media_type;
    uint32_t width;
    uint32_t height;
    uint32_t audio_format; /* Sample rate in the upper 24 bits, channel count in the lower 8. */
    double frame_rate;
    double bit_rate;
    mine_reader_time duration;
    mine_reader_time start;
} mine_reader_track;
typedef struct {
    mine_reader_track track;
    uint32_t bits_per_sample;
    char codec[48];
} mine_reader_metadata_track;

typedef struct {
    mine_reader_time start;
    mine_reader_time end; /* valid == 0 means no finite endpoint. */
} mine_reader_range;

typedef struct {
    uint32_t width;
    uint32_t height;
    mine_reader_time pts;
    mine_reader_time duration;
} mine_reader_frame;

typedef struct {
    void *data;
    uint64_t stride;
    uint64_t capacity;
} mine_reader_plane;
typedef struct {
    uint32_t *pixels; /* Owned opaque BGRA8 snapshot; free with guest free(). */
    uint32_t width,height;
} mine_reader_bitmap;
typedef struct {
    mine_reader_time time,before,after; /* before/after.valid == 0: unbounded. */
    uint32_t maximum_width,maximum_height;
    uint32_t preferred_transform;
} mine_reader_image_request;
typedef struct { uint32_t sample_rate,channels,channel_labels[32]; } mine_reader_audio_info;
typedef struct {
    const float *samples; /* Interleaved float; borrowed until next/close. */
    int64_t start; /* Absolute output-rate sample position in the source timeline. */
    uint32_t frames,channels,sample_rate,reserved;
} mine_reader_audio_frame;
typedef struct {
    const uint8_t *bytes; /* Borrowed until the next read or close. */
    uint32_t length;
    uint32_t format;
    mine_reader_time start,duration;
} mine_reader_text_packet;

/* Borrowed demuxed video data. Configuration lives until close, packet data
 * until the next read or seek. Decoded pixels never pass through this ABI. */
typedef struct {
    const uint8_t *avcc;uint32_t length,width,height;
    int32_t primaries,transfer,matrix;
} mine_reader_h264_config;
enum {
    MINE_READER_COLOR_RANGE_UNSPECIFIED,
    MINE_READER_COLOR_RANGE_VIDEO,
    MINE_READER_COLOR_RANGE_FULL,
};
typedef struct {
    const uint8_t *configuration;uint32_t length,width,height,codec;
    int32_t primaries,transfer,matrix;
    int32_t color_range; /* Uses the original LP64 tail padding. */
} mine_reader_video_config;
typedef struct {
    const uint8_t *data;uint32_t length,reserved;
    mine_reader_time pts,dts,duration;
} mine_reader_video_packet;
typedef mine_reader_video_packet mine_reader_h264_packet;

enum { MINE_READER_SAMPLE_KEY=1, MINE_READER_SAMPLE_DISPOSABLE=2 };
typedef struct {
    int64_t position,pts,dts,duration;
    uint32_t length,flags;
} mine_reader_sample;
typedef struct {
    uint32_t media_type,codec,count,time_scale;
    uint32_t width,height,aspect_width,aspect_height;
    int32_t primaries,transfer,matrix;
    uint32_t sample_rate,channels;
    union {
        uint32_t frames_per_packet;    /* Audio sample description. */
        uint32_t sample_entry_depth;   /* ProRes MOV visual sample entry. */
    };
    const uint8_t *configuration;
    uint32_t configuration_length;
    int32_t color_range; /* Uses the original LP64 tail padding. */
} mine_reader_sample_table;

#ifdef __cplusplus
extern "C" {
#endif
int32_t mine_host_asset_reader_probe(int32_t fd, mine_reader_track **tracks, uint32_t *count);
/* Return track details and container tags from a single demux. The guest owns both buffers. */
int32_t mine_host_asset_reader_metadata(int32_t fd, mine_reader_metadata_track **tracks, uint32_t *count,
                                      void **tags, uint64_t *tag_length);
/* The guest owns the packed, NUL-terminated UTF-8 key/value pairs. -1 selects the container. */
int32_t mine_host_asset_reader_tags(int32_t fd, int32_t stream_index, void **bytes, uint64_t *length);
int32_t mine_host_asset_reader_h264_open(int32_t fd,int32_t stream,void **reader,mine_reader_h264_config *configuration);
int32_t mine_host_asset_reader_h264_seek(void *reader,mine_reader_time start);
int32_t mine_host_asset_reader_h264_next(void *reader,mine_reader_h264_packet *packet);
void mine_host_asset_reader_h264_close(void *reader);
int32_t mine_host_asset_reader_video_open(int32_t fd,int32_t stream,void **reader,mine_reader_video_config *configuration);
int32_t mine_host_asset_reader_video_open_with_hdr(int32_t fd,int32_t stream,void **reader,
                                                 mine_reader_video_config *,mine_hdr10_metadata *);
int32_t mine_host_asset_reader_video_seek(void *reader,mine_reader_time start);
int32_t mine_host_asset_reader_video_next(void *reader,mine_reader_video_packet *packet);
void mine_host_asset_reader_video_close(void *reader);
/* Inspect the stream description without indexing its sample packets. The
 * caller owns the configuration allocation and may release it with free(). */
int32_t mine_host_asset_reader_track_format(int32_t fd,int32_t stream,void **storage,mine_reader_sample_table *);
int32_t mine_host_asset_reader_track_format_with_hdr(int32_t fd,int32_t stream,void **storage,
                                                    mine_reader_sample_table *,mine_hdr10_metadata *);
/* The returned guest allocation owns the sample records and codec configuration.
 * Sample byte positions address the original file descriptor. */
int32_t mine_host_asset_reader_sample_table(int32_t fd,int32_t stream,mine_reader_sample **,mine_reader_sample_table *);
int32_t mine_host_asset_reader_sample_table_with_hdr(int32_t fd,int32_t stream,mine_reader_sample **,
                                                     mine_reader_sample_table *,mine_hdr10_metadata *);
int32_t mine_host_asset_reader_open(int32_t fd, int32_t stream_index, void **reader);
int32_t mine_host_asset_reader_open_packed_prores(int32_t fd,int32_t stream_index,uint32_t pixel_format,void **reader);
int32_t mine_host_asset_reader_ranges(void *reader, const mine_reader_range *ranges, uint32_t count);
int32_t mine_host_asset_reader_next(void *reader, mine_reader_frame *frame);
int32_t mine_host_asset_reader_copy(void *reader, const mine_reader_plane planes[3]);
int32_t mine_host_asset_reader_copy_image(void *reader,uint32_t pixel_format,const mine_reader_plane planes[3]);
int32_t mine_host_asset_reader_bitmap(void *reader,uint32_t maximum_width,uint32_t maximum_height,mine_reader_bitmap *bitmap);
int32_t mine_host_asset_reader_image_at(int32_t fd,int32_t stream,const mine_reader_image_request *request,mine_reader_bitmap *bitmap,mine_reader_time *actual);
void mine_host_asset_reader_close(void *reader);
int32_t mine_host_asset_reader_audio_open(int32_t fd,int32_t stream,uint32_t sample_rate,uint32_t channels,void **reader,mine_reader_audio_info *info);
int32_t mine_host_asset_reader_audio_range(void *reader,int64_t begin,int64_t end);
int32_t mine_host_asset_reader_audio_next(void *reader,mine_reader_audio_frame *frame);
void mine_host_asset_reader_audio_close(void *reader);
int32_t mine_host_asset_reader_text_open(int32_t fd,int32_t stream,void **reader);
int32_t mine_host_asset_reader_text_next(void *reader,mine_reader_text_packet *packet);
void mine_host_asset_reader_text_close(void *reader);
#ifdef __cplusplus
}
#endif
