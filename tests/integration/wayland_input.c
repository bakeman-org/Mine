/* SPDX-License-Identifier: MIT */
#include <inttypes.h>
#include <linux/input-event-codes.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <wayland-client.h>
#include "fake-input-client.h"

static struct org_kde_kwin_fake_input *input;

static void global(void *data, struct wl_registry *registry, uint32_t name,
                   const char *interface, uint32_t version) {
    (void)data;
    if (version >= 3 && !strcmp(interface, "org_kde_kwin_fake_input")) {
#ifdef ORG_KDE_KWIN_FAKE_INPUT_KEYBOARD_KEY_SINCE_VERSION
        const uint32_t keyboard_version = ORG_KDE_KWIN_FAKE_INPUT_KEYBOARD_KEY_SINCE_VERSION;
        uint32_t input_version = version >= keyboard_version ? keyboard_version : 3;
#else
        uint32_t input_version = 3;
#endif
        input = wl_registry_bind(registry, name, &org_kde_kwin_fake_input_interface, input_version);
    }
}

static void removed(void *data, struct wl_registry *registry, uint32_t name) {
    (void)data;
    (void)registry;
    (void)name;
}

static uint64_t raw_time(void) {
    struct timespec now;
    clock_gettime(CLOCK_MONOTONIC_RAW, &now);
    return (uint64_t)now.tv_sec * 1000000000 + now.tv_nsec;
}

int main(void) {
    const char *socket = getenv("WAYLAND_DISPLAY");
    const char *isolated = getenv("MINE_ISOLATED_UI");
    const char *runtime = getenv("XDG_RUNTIME_DIR");
    const char *directory = runtime ? strrchr(runtime, '/') : NULL;
    if (!isolated || strcmp(isolated, "1") || !socket || strcmp(socket, "mine-ui-test") ||
        !directory || strncmp(directory, "/mine-window-capture-", sizeof("/mine-window-capture-") - 1) ||
        getenv("WAYLAND_SOCKET"))
        return 2;
    struct wl_display *display = wl_display_connect(socket);
    if (!display) return 3;
    struct wl_registry *registry = wl_display_get_registry(display);
    static const struct wl_registry_listener listener = {global, removed};
    wl_registry_add_listener(registry, &listener, NULL);
    if (wl_display_roundtrip(display) < 0 || !input) return 4;
    org_kde_kwin_fake_input_authenticate(input, "Mine latency test", "Owned virtual KWin only");
    if (wl_display_roundtrip(display) < 0) return 5;
    puts("ready");
    fflush(stdout);

    char line[100];
    while (fgets(line, sizeof(line), stdin)) {
        unsigned state;
#ifdef ORG_KDE_KWIN_FAKE_INPUT_KEYBOARD_KEY_SINCE_VERSION
        unsigned code;
#endif
        double x, y;
        uint64_t before = raw_time();
        if (sscanf(line, "move %lf %lf", &x, &y) == 2)
            org_kde_kwin_fake_input_pointer_motion_absolute(input, wl_fixed_from_double(x), wl_fixed_from_double(y));
        else if (sscanf(line, "button %u", &state) == 1 && state <= 1)
            org_kde_kwin_fake_input_button(input, BTN_LEFT, state);
#ifdef ORG_KDE_KWIN_FAKE_INPUT_KEYBOARD_KEY_SINCE_VERSION
        else if (org_kde_kwin_fake_input_get_version(input) >= ORG_KDE_KWIN_FAKE_INPUT_KEYBOARD_KEY_SINCE_VERSION &&
                 sscanf(line, "key %u %u", &code, &state) == 2 && state <= 1)
            org_kde_kwin_fake_input_keyboard_key(input, code, state);
#endif
        else
            return 6;
        if (wl_display_roundtrip(display) < 0) return 7;
        printf("%" PRIu64 " %" PRIu64 "\n", before, raw_time());
        fflush(stdout);
    }
    wl_proxy_destroy((struct wl_proxy *)input);
    wl_registry_destroy(registry);
    wl_display_disconnect(display);
}
