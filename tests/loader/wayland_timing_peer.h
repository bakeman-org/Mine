/* SPDX-License-Identifier: MIT */
#include "mine-presentation-time-server.h"
#include <time.h>

static struct wl_resource *timingRequests[2];
static struct wl_client *timingClient;
static unsigned timingRequestCount, timingCommitCount;
static const uint64_t fixtureRefresh = 17000000;

static void requestTiming(struct wl_client *client, struct wl_resource *manager,
                          struct wl_resource *surface, uint32_t id) {
    (void)manager;
    (void)surface;
    unsigned slot = timingRequestCount % 2;
    CHECK(!timingRequests[slot]);
    timingRequests[slot] = wl_resource_create(client, &wp_presentation_feedback_interface, 3, id);
    CHECK(timingRequests[slot]);
    timingClient = client;
    ++timingRequestCount;
}

static void bindTiming(struct wl_client *client, void *data, uint32_t version, uint32_t id) {
    (void)data;
    CHECK(version == 3);
    static const struct wp_presentation_interface methods = {
        .destroy = destroy, .feedback = requestTiming
    };
    struct wl_resource *resource = wl_resource_create(client, &wp_presentation_interface, version, id);
    CHECK(resource);
    wl_resource_set_implementation(resource, &methods, NULL, NULL);
    wp_presentation_send_clock_id(resource, CLOCK_MONOTONIC_RAW);
}

static void sendTiming(unsigned slot, uint64_t stamp, uint32_t sequence, uint32_t flags) {
    struct wl_resource *feedback = timingRequests[slot];
    CHECK(feedback);
    wp_presentation_feedback_send_presented(feedback, 0, stamp / 1000000000, stamp % 1000000000,
        fixtureRefresh, 0, sequence, WP_PRESENTATION_FEEDBACK_KIND_VSYNC | flags);
    wl_resource_destroy(feedback);
    timingRequests[slot] = NULL;
}

static enum wl_iterator_result changeMode(struct wl_resource *resource, void *data) {
    (void)data;
    if (strcmp(wl_resource_get_class(resource), wl_output_interface.name))
        return WL_ITERATOR_CONTINUE;
    wl_output_send_mode(resource, WL_OUTPUT_MODE_CURRENT, 800, 600, 60000);
    wl_output_send_done(resource);
    return WL_ITERATOR_STOP;
}

static void presentationCommit(void) {
    ++timingCommitCount;
    CHECK(timingRequestCount == timingCommitCount);
    // Hold the first reply until both buffers are submitted.
    if (timingCommitCount == 1)
        return;
    struct timespec now;
    CHECK(!clock_gettime(CLOCK_MONOTONIC_RAW, &now));
    uint64_t stamp = (uint64_t)now.tv_sec * 1000000000 + now.tv_nsec;
    if (timingCommitCount == 2) {
        sendTiming(0, stamp - fixtureRefresh, 10, WP_PRESENTATION_FEEDBACK_KIND_FIXED_RATE);
        sendTiming(1, stamp, 11, WP_PRESENTATION_FEEDBACK_KIND_FIXED_RATE);
    } else if (timingCommitCount == 3) {
        wl_client_for_each_resource(timingClient, changeMode, NULL);
        // Deliver a late fixed-rate reply from before the mode change.
        sendTiming(0, stamp - fixtureRefresh, 17, WP_PRESENTATION_FEEDBACK_KIND_FIXED_RATE);
    } else {
        CHECK(timingCommitCount == 4);
        sendTiming(1, stamp, 18, WP_PRESENTATION_FEEDBACK_KIND_VARIABLE_RATE);
    }
}

static void bindTimingOutput(struct wl_client *client, void *data, uint32_t version, uint32_t id) {
    (void)data;
    struct wl_resource *output = wl_resource_create(client, &wl_output_interface, version, id);
    CHECK(output);
    wl_output_send_geometry(output, 0, 0, 300, 170, WL_OUTPUT_SUBPIXEL_UNKNOWN,
                            "Mine", "Controlled timing", WL_OUTPUT_TRANSFORM_NORMAL);
    wl_output_send_mode(output, WL_OUTPUT_MODE_CURRENT | WL_OUTPUT_MODE_PREFERRED, 640, 480, 60000);
    wl_output_send_scale(output, 1);
    wl_output_send_done(output);
}
