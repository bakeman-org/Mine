// SPDX-License-Identifier: MIT
#pragma once

#include <condition_variable>
#include <cstdint>
#include <memory>
#include <mutex>
#include <vector>

namespace mine {
struct WindowCaptureFrame {
    uint32_t width = 0, height = 0;
    int64_t pts = 0;
    std::vector<uint32_t> pixels;
};

struct WindowCaptureSource {
    std::mutex mutex;
    std::condition_variable changed;
    std::shared_ptr<const WindowCaptureFrame> latest;
    bool closed = false;
};

std::shared_ptr<WindowCaptureSource> wayland_capture_window(int64_t number);
void wayland_publish_window_frame(const std::shared_ptr<WindowCaptureSource> &,
                                  std::shared_ptr<WindowCaptureFrame>);
} // namespace mine
