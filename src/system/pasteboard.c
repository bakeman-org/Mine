/* SPDX-License-Identifier: MIT */
#include <mine/pasteboard_abi.h>
extern int64_t mine_host_clipboard_set(const struct mine_clip_entry *, size_t, int64_t);
extern int64_t mine_host_clipboard_read(const char *, void **, size_t *);
int64_t mine_clipboard_set(const struct mine_clip_entry *e, size_t n, int64_t expected) {
    return mine_host_clipboard_set(e, n, expected);
}
int64_t mine_clipboard_read(const char *mime, void **bytes, size_t *length) {
    return mine_host_clipboard_read(mime, bytes, length);
}
