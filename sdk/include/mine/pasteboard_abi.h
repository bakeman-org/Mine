/* SPDX-License-Identifier: MIT */
#pragma once
#include <stddef.h>
#include <stdint.h>
struct mine_clip_entry {
    const char *mime;
    const void *data;
    size_t length;
};
#ifdef __cplusplus
extern "C" {
#endif
int64_t mine_clipboard_set(const struct mine_clip_entry *entries, size_t count, int64_t expected);
int64_t mine_clipboard_read(const char *mime, void **bytes, size_t *length);
#ifdef __cplusplus
}
#endif
