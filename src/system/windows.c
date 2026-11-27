/* SPDX-License-Identifier: MIT */
#include <mine/window_abi.h>
extern int mine_host_window_open(int64_t, int32_t, int32_t, const char *);
extern int mine_host_window_display_fd(void);
extern int mine_host_window_read(void);
extern int mine_host_window_next(struct mine_window_event *);
extern void mine_host_window_trace_input(int64_t, uint32_t, uint64_t);
extern void mine_host_window_cursor(const char *, int);
void mine_window_cursor(const char *name, int hidden) {
    mine_host_window_cursor(name, hidden);
}
extern int mine_host_window_cursor_image(int32_t,int32_t,int32_t,int32_t,int32_t,const uint32_t *,int);
int mine_window_cursor_image(int32_t width,int32_t height,int32_t scale,
                             int32_t hotX,int32_t hotY,const uint32_t *pixels,int hidden) {
    return mine_host_window_cursor_image(width,height,scale,hotX,hotY,pixels,hidden);
}
extern int mine_host_window_pointer_associate(int);
extern int64_t mine_host_window_pointer_focused_window(void);
extern int mine_host_window_pointer_warp(int64_t, double, double);
extern void mine_host_window_pointer_delta(double *, double *);
extern int mine_host_window_key_is_pressed(uint32_t);
extern int mine_host_window_haptic_feedback(uint32_t);
int mine_window_pointer_associate(int connected) {
    return mine_host_window_pointer_associate(connected);
}
int64_t mine_window_pointer_focused_window(void) {
    return mine_host_window_pointer_focused_window();
}
int mine_window_pointer_warp(int64_t number, double x, double y) {
    return mine_host_window_pointer_warp(number, x, y);
}
void mine_window_pointer_delta(double *dx, double *dy) {
    mine_host_window_pointer_delta(dx, dy);
}
int mine_window_key_is_pressed(uint32_t keyCode) {
    return mine_host_window_key_is_pressed(keyCode);
}
int mine_window_haptic_feedback(uint32_t pattern) {
    return mine_host_window_haptic_feedback(pattern);
}
extern int mine_host_window_title(int64_t, const char *);
extern int mine_host_window_parent(int64_t, int64_t);
extern int mine_host_window_present(int64_t, int32_t, int32_t, const uint32_t *);
extern int mine_host_window_present_scaled(int64_t,int32_t,int32_t,int32_t,const uint32_t *);
extern void mine_host_window_close(int64_t);
int mine_window_open(int64_t n, int32_t w, int32_t h, const char *title) {
    return mine_host_window_open(n, w, h, title);
}
int mine_window_display_fd(void) {
    return mine_host_window_display_fd();
}
int mine_window_read(void) {
    return mine_host_window_read();
}
int mine_window_next(struct mine_window_event *event) {
    return mine_host_window_next(event);
}
void mine_window_trace_input(int64_t number, uint32_t eventType, uint64_t inputTime) {
    mine_host_window_trace_input(number, eventType, inputTime);
}
int mine_window_title(int64_t n, const char *s) {
    return mine_host_window_title(n, s);
}
int mine_window_parent(int64_t n, int64_t parent) {
    return mine_host_window_parent(n, parent);
}
int mine_window_present(int64_t n, int32_t w, int32_t h, const uint32_t *p) {
    return mine_host_window_present(n, w, h, p);
}
int mine_window_present_scaled(int64_t n,int32_t w,int32_t h,int32_t scale,const uint32_t *p) {
    return mine_host_window_present_scaled(n,w,h,scale,p);
}
void mine_window_close(int64_t n) {
    mine_host_window_close(n);
}

extern uint32_t mine_host_window_output(int64_t);
uint32_t mine_window_output(int64_t n) { return mine_host_window_output(n); }
extern int mine_host_window_backing_scale(int64_t);
int mine_window_backing_scale(int64_t n) { return mine_host_window_backing_scale(n); }
extern int mine_host_window_fullscreen_state(int64_t);
int mine_window_fullscreen_state(int64_t n) { return mine_host_window_fullscreen_state(n); }
extern int mine_host_window_on_active_space(int64_t);
int mine_window_on_active_space(int64_t n) { return mine_host_window_on_active_space(n); }
extern int mine_host_window_begin_move(int64_t,uint32_t);
int mine_window_begin_move(int64_t n,uint32_t serial) { return mine_host_window_begin_move(n,serial); }
extern int mine_host_window_set_fullscreen(int64_t,int);
int mine_window_set_fullscreen(int64_t n,int enabled) { return mine_host_window_set_fullscreen(n,enabled); }
extern int mine_host_window_minimize(int64_t);
extern int mine_host_window_set_maximized(int64_t,int);
extern int mine_host_window_maximized_state(int64_t);
int mine_window_minimize(int64_t n) { return mine_host_window_minimize(n); }
int mine_window_set_maximized(int64_t n,int enabled) { return mine_host_window_set_maximized(n,enabled); }
int mine_window_maximized_state(int64_t n) { return mine_host_window_maximized_state(n); }
extern int mine_host_window_set_size_limits(int64_t,int32_t,int32_t,int32_t,int32_t);
int mine_window_set_size_limits(int64_t n,int32_t a,int32_t b,int32_t c,int32_t d) { return mine_host_window_set_size_limits(n,a,b,c,d); }
extern int mine_host_window_set_opaque(int64_t,int);
int mine_window_set_opaque(int64_t n,int opaque) { return mine_host_window_set_opaque(n,opaque); }
extern int mine_host_window_set_ignores_mouse(int64_t,int);
int mine_window_set_ignores_mouse(int64_t n,int ignores) { return mine_host_window_set_ignores_mouse(n,ignores); }
extern void mine_host_window_set_activation_token(const char *);
extern int mine_host_window_activate(int64_t);
void mine_window_set_activation_token(const char *token) { mine_host_window_set_activation_token(token); }
int mine_window_activate(int64_t n) { return mine_host_window_activate(n); }

extern int mine_host_window_popup_open(int64_t,int64_t,const struct mine_window_popup_options *);
int mine_window_popup_open(int64_t n,int64_t parent,const struct mine_window_popup_options *options) {
    return mine_host_window_popup_open(n,parent,options);
}

extern int mine_host_window_sheet_open(int64_t,int64_t,int32_t,int32_t,int32_t,int32_t);
extern int mine_host_window_sheet_place(int64_t,int64_t,int32_t,int32_t);
extern int mine_host_window_sheet_size_matches(int64_t,int32_t,int32_t);
int mine_window_sheet_open(int64_t n,int64_t parent,int32_t x,int32_t y,int32_t w,int32_t h) { return mine_host_window_sheet_open(n,parent,x,y,w,h); }
int mine_window_sheet_place(int64_t n,int64_t parent,int32_t x,int32_t y) { return mine_host_window_sheet_place(n,parent,x,y); }
int mine_window_sheet_size_matches(int64_t n,int32_t w,int32_t h) { return mine_host_window_sheet_size_matches(n,w,h); }

extern int mine_host_window_child_open(int64_t,int64_t,int32_t,int32_t,int32_t,int32_t,int);
extern int mine_host_window_child_place(int64_t,int64_t,int32_t,int32_t,int64_t,int);
int mine_window_child_open(int64_t n,int64_t parent,int32_t x,int32_t y,int32_t w,int32_t h,int above) {return mine_host_window_child_open(n,parent,x,y,w,h,above);}
int mine_window_child_place(int64_t n,int64_t parent,int32_t x,int32_t y,int64_t sibling,int above) {return mine_host_window_child_place(n,parent,x,y,sibling,above);}
