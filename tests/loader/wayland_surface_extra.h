/* SPDX-License-Identifier: MIT
 * Shared wl_surface request handlers for the private test compositors.
 *
 * Mine's window and cursor surfaces legitimately use HiDPI buffer scale and
 * frame callbacks. When a fixture omits those members libwayland-server logs
 * "listener function for opcode N of wl_surface is NULL" and kills the peer,
 * which looks like a client bug. Implement every request so fixtures fail only
 * on behaviour they actually validate.
 */
#ifndef MINE_WAYLAND_SURFACE_EXTRA_H
#define MINE_WAYLAND_SURFACE_EXTRA_H
#include <wayland-server.h>

static inline void mineFixtureBufferScale(struct wl_client *client, struct wl_resource *surface,
                                          int32_t scale) {
    (void)client;
    (void)surface;
    /* Wayland allows 1..8; a zero/negative scale is a client protocol error. */
    if (scale < 1 || scale > 8)
        wl_resource_post_error(surface, WL_SURFACE_ERROR_INVALID_SCALE,
                               "invalid buffer scale %d", scale);
}

static inline void mineFixtureBufferTransform(struct wl_client *client, struct wl_resource *surface,
                                              int32_t transform) {
    (void)client;
    (void)surface;
    if (transform < 0 || transform > 7)
        wl_resource_post_error(surface, WL_SURFACE_ERROR_INVALID_TRANSFORM,
                               "invalid buffer transform %d", transform);
}

static inline void mineFixtureFrame(struct wl_client *client, struct wl_resource *surface,
                                    uint32_t callback) {
    (void)surface;
    struct wl_resource *resource = wl_resource_create(client, &wl_callback_interface, 1, callback);
    if (!resource) {
        wl_client_post_no_memory(client);
        return;
    }
    wl_callback_send_done(resource, wl_display_next_serial(wl_client_get_display(client)));
    wl_resource_destroy(resource);
}

static inline void mineFixtureDamageBuffer(struct wl_client *client, struct wl_resource *surface,
                                            int32_t x, int32_t y, int32_t width, int32_t height) {
    (void)client;
    (void)surface;
    (void)x;
    (void)y;
    (void)width;
    (void)height;
}

static inline void mineFixtureSetInputRegion(struct wl_client *client, struct wl_resource *surface,
                                             struct wl_resource *region) {
    (void)client;
    (void)surface;
    (void)region;
}

static inline void mineFixtureOffset(struct wl_client *client, struct wl_resource *surface, int32_t x,
                                     int32_t y) {
    (void)client;
    (void)surface;
    (void)x;
    (void)y;
}

#endif
