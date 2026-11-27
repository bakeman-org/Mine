/* SPDX-License-Identifier: MIT */
#pragma once
#include <stddef.h>
#include <stdint.h>

enum {
    MINE_NOTIFY_ACTIONS = 1u << 0,
    MINE_NOTIFY_SOUND = 1u << 1,
    MINE_NOTIFY_BODY_MARKUP = 1u << 2,
    MINE_NOTIFY_INLINE_REPLY = 1u << 3,
};
enum {
    MINE_NOTIFY_OK = 0,
    MINE_NOTIFY_DENIED,
    MINE_NOTIFY_UNAVAILABLE,
    MINE_NOTIFY_INVALID,
    MINE_NOTIFY_FAILED,
};
enum {
    MINE_NOTIFY_ACTION = 1,
    MINE_NOTIFY_CLOSED,
    MINE_NOTIFY_ACTIVATION,
    MINE_NOTIFY_REPLY,
};

#define MINE_NOTIFY_EVENT_TEXT_CAPACITY 1024

typedef struct {
    uint32_t kind;
    uint32_t identifier;
    uint32_t reason;
    char text[MINE_NOTIFY_EVENT_TEXT_CAPACITY];
} mine_notification_event;

#ifdef __cplusplus
extern "C" {
#endif
int32_t mine_host_notification_open(void **transport, uint32_t *capabilities, int32_t *fd);
void mine_host_notification_close(void *transport);
int32_t mine_host_notification_send(void *transport, const char *app, uint32_t replace,
    const char *title, const char *body, const char *const *actions, size_t actionCount,
    int32_t silent, uint32_t *identifier);
typedef struct { const char *image_path, *sound_file; } mine_notification_media;
typedef struct {
    mine_notification_media media;
    const char *reply_button_title;
    const char *reply_placeholder;
} mine_notification_delivery;
int32_t mine_host_notification_send_media(void *transport, const char *app, uint32_t replace,
    const char *title, const char *body, const char *const *actions, size_t actionCount,
    int32_t silent, uint32_t *identifier, const mine_notification_media *media);
int32_t mine_host_notification_send_delivery(void *transport, const char *app, uint32_t replace,
    const char *title, const char *body, const char *const *actions, size_t actionCount,
    int32_t silent, uint32_t *identifier, const mine_notification_delivery *delivery);
int32_t mine_host_notification_remove(void *transport, uint32_t identifier);
int32_t mine_host_notification_next(void *transport, mine_notification_event *event);
#ifdef __cplusplus
}
#endif
