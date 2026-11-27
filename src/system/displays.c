/* SPDX-License-Identifier: MIT */
#include <mine/display_abi.h>
extern int mine_host_visit_displays(mine_display_visitor, void *);
extern int mine_host_get_display_mode(uint32_t,struct mine_display_mode_info *);
extern int mine_host_visit_display_timings(uint32_t, mine_display_timing_visitor, void *);
extern int mine_host_copy_display_presentation(uint32_t, struct mine_display_presentation *);
extern int mine_host_copy_display_uuid(uint32_t, uint8_t *);
extern uint32_t mine_host_find_display_uuid(const uint8_t *);
extern int mine_host_display_brightness(float *);
extern int mine_host_screen_pick_color(double *);
int mine_visit_display_timings(uint32_t id, mine_display_timing_visitor visit, void *context) {
    return mine_host_visit_display_timings(id, visit, context);
}
int mine_visit_displays(mine_display_visitor visit, void *context) {
    return mine_host_visit_displays(visit, context);
}
int mine_copy_display_presentation(uint32_t id, struct mine_display_presentation *sample) {
    return mine_host_copy_display_presentation(id, sample);
}
int mine_get_display_mode(uint32_t id,struct mine_display_mode_info *info) {
    return mine_host_get_display_mode(id,info);
}
int mine_copy_display_uuid(uint32_t id, uint8_t uuid[16]) {
    return mine_host_copy_display_uuid(id, uuid);
}
uint32_t mine_find_display_uuid(const uint8_t uuid[16]) {
    return mine_host_find_display_uuid(uuid);
}
int mine_display_brightness(float *out) { return mine_host_display_brightness(out); }
int mine_pick_screen_color(double rgb[3]) { return mine_host_screen_pick_color(rgb); }
