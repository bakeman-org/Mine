// SPDX-License-Identifier: MIT
#pragma once
#include <cstddef>
#include <cstdint>
#include <memory>
#include <string>
struct wl_display;
struct wl_surface;
struct mine_display_presentation;
struct mine_gfx_peer_wake;
namespace mine {
struct WaylandGLWindow;
struct WaylandUIWindow;
struct WaylandUISwapTrace;
struct WindowCaptureSource;
struct WindowCaptureFrame;

#ifndef EGL_PLATFORM_X11_EXT
#define EGL_PLATFORM_X11_EXT 0x313D
#endif

uintptr_t x11_window_symbol(const std::string &name);
uintptr_t x11_displays_symbol(const std::string &name);

void x11_note_application_launch();
void x11_close_window(int64_t number);
void x11_destroy_drawable(void *native);
wl_display *x11_display_for_adapter();
wl_display *x11_gl_display();
void x11_request_presentation(wl_surface *, int64_t window, const char *route);
int x11_copy_display_presentation(uint32_t id, mine_display_presentation *out);
std::shared_ptr<WaylandGLWindow> x11_gl_create(int64_t parent, int x, int y,
                                               int width, int height, int scale,
                                               bool externalVideo);
bool x11_gl_update(const std::shared_ptr<WaylandGLWindow> &window, int x, int y,
                   int width, int height, int scale);
std::shared_ptr<WaylandUIWindow> x11_ui_create(int64_t parent, int width, int height, int scale);
void x11_ui_remember_peer(const std::shared_ptr<WaylandUIWindow> &,
                          const std::shared_ptr<mine_gfx_peer_wake> &);
bool x11_ui_has_focus(const std::shared_ptr<WaylandUIWindow> &);
bool x11_ui_update(const std::shared_ptr<WaylandUIWindow> &, int width, int height, int scale);
bool x11_ui_before_present(const std::shared_ptr<WaylandUIWindow> &, uint64_t *,
                           std::shared_ptr<WaylandUISwapTrace> *trace);
uint64_t x11_ui_trace_now();
void x11_ui_record_swap(const std::shared_ptr<WaylandUISwapTrace> &, uint64_t, uint64_t,
                        int fence, bool swapped);
bool x11_ui_after_present(const std::shared_ptr<WaylandUIWindow> &, uint64_t,
                          std::shared_ptr<WindowCaptureSource> *capture);
std::shared_ptr<WindowCaptureSource> x11_capture_window(int64_t number);
void x11_publish_window_frame(const std::shared_ptr<WindowCaptureSource> &,
                              std::shared_ptr<WindowCaptureFrame> frame);
} // namespace mine
