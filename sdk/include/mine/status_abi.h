/* SPDX-License-Identifier: MIT */
#pragma once
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
/* One SOCK_SEQPACKET message: header followed by token_length UTF-8 bytes.
 * length includes the header. No terminator or padding follows the token. */
struct mine_status_event_packet {
    int64_t action;
    uint32_t length, token_length;
};
/* VIEW_INPUT preserves the v1 header and UTF-8 activation-token prefix.
 * One mine_window_event follows the token (window identifies the published
 * NSMenuItem id). Classic menu views receive allocation/mouse/scroll input;
 * keyboard navigation and equivalents stay in menu handling.
 * It is used only when a snapshot contains a custom view, never exported
 * as a D-BusMenu widget. Older peers continue to send token-only v1 events. */
#define MINE_STATUS_EVENT_VIEW_INPUT (-3)
#define MINE_STATUS_EVENT_MAX_BYTES (128u * 1024u)
void *mine_status_open(void);
int mine_status_update(void *handle, const void *json, size_t length);
int mine_status_event(void *handle, int64_t *action);
/* The caller owns this blocking duplicate. Closing the peer wakes its reader. */
int mine_status_event_fd(void *handle);
void mine_status_close(void *handle);
#ifdef __cplusplus
}
#endif
