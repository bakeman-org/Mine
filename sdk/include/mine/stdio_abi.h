/* SPDX-License-Identifier: MIT */
#ifndef MINE_STDIO_ABI_H
#define MINE_STDIO_ABI_H
#include <stdint.h>
enum mine_wide_stream_operation {
    MINE_WIDE_STREAM_ORIENT, MINE_WIDE_STREAM_READ, MINE_WIDE_STREAM_WRITE, MINE_WIDE_STREAM_PUSH
};
struct mine_stdio_buffer {
    unsigned char *base;
    int size;
};
struct mine_stdio_state {
    union {
        unsigned char bytes[128];
        int64_t alignment;
    } conversion;
    void *locale;
    int orientation;
};
struct mine_stdio_file {
    unsigned char *position;
    int read_count, write_count;
    int16_t flags, descriptor;
    struct mine_stdio_buffer buffer;
    int line_buffer_size;
    void *cookie, *close, *read, *seek, *write;
    struct mine_stdio_buffer unget;
    struct mine_stdio_state *extra;
    int saved_read_count;
    unsigned char unget_buffer[3], byte_buffer[1];
    struct mine_stdio_buffer line_buffer;
    int block_size;
    int64_t offset;
};
#endif
