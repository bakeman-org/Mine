/* SPDX-License-Identifier: MIT */
#pragma once
#include <stddef.h>
#include <stdint.h>
struct mine_display_info {
    uint32_t id;
    int32_t x, y, width, height, refresh_millihz;
    int32_t scale;
    char name[128];
};
typedef void (*mine_display_visitor)(const struct mine_display_info *, void *);
struct mine_display_mode_info {
    uint32_t struct_size,id,pixel_width,pixel_height;
    int32_t refresh_millihz;
    uint32_t builtin_known,builtin;
    uint32_t clockwise_rotation_degrees;
};
#define MINE_DISPLAY_MODE_INFO_V1_SIZE offsetof(struct mine_display_mode_info, clockwise_rotation_degrees)
struct mine_display_timing {
    uint32_t pixel_width, pixel_height, logical_width, logical_height;
    int32_t refresh_millihz;
    uint32_t physical_width_mm, physical_height_mm;
    uint32_t io_flags, current;
};
struct mine_display_presentation {
    uint64_t host_time_ns;
    /* Zero while the compositor has no periodic refresh prediction. */
    uint32_t refresh_ns;
    uint32_t measured_refresh_ns;
};
typedef void (*mine_display_timing_visitor)(const struct mine_display_timing *, void *);
#ifdef __cplusplus
extern "C" {
#endif
int mine_visit_displays(mine_display_visitor, void *context);
int mine_get_display_mode(uint32_t id,struct mine_display_mode_info *);
int mine_visit_display_timings(uint32_t id, mine_display_timing_visitor, void *context);
/* The compositor's latest presented frame in the mach_absolute_time domain. */
int mine_copy_display_presentation(uint32_t id, struct mine_display_presentation *);
int mine_copy_display_uuid(uint32_t id, uint8_t uuid[16]);
uint32_t mine_find_display_uuid(const uint8_t uuid[16]);
/* 0-1 backlight fraction from sysfs. Returns 0 on success. */
int mine_display_brightness(float *out);
/* User-selected sRGB components. Returns 0 on selection. */
int mine_pick_screen_color(double rgb[3]);
#ifdef __cplusplus
}
#endif
