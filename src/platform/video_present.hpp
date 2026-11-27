// SPDX-License-Identifier: MIT
#pragma once
#include "glsl_video.hpp"
#include "window_gl.hpp"
#include <EGL/egl.h>
namespace mine {
// A GL back-buffer is opaque on the CGL child. The packed color image may be
// published directly only to a compositor on this physical graphics device.
class VideoPresenter {
    struct Impl;
    std::shared_ptr<Impl> impl;

  public:
    explicit VideoPresenter(wl_display *);
    ~VideoPresenter();
    std::string mainPhysicalDevice() const;
    bool accepts(const mine_gfx_interop_info &, uint64_t modifier);
    bool present(const std::shared_ptr<WaylandGLWindow> &, const VideoCommand &,
                 const mine_gfx_interop_info &, uint64_t modifier, unsigned width,
                 unsigned height);
};
} // namespace mine
