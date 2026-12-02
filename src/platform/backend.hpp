// SPDX-License-Identifier: MIT
#pragma once
#include <cstdlib>
#include <cstring>

namespace mine {
enum class GuiBackend { Wayland, X11 };

inline GuiBackend gui_backend() {
#ifdef MINE_HAVE_X11
    static const GuiBackend selected = [] {
        const char *forced = std::getenv("MINE_PLATFORM");
        if (forced && !std::strcmp(forced, "x11"))
            return GuiBackend::X11;
        if (forced && !std::strcmp(forced, "wayland"))
            return GuiBackend::Wayland;
        if (std::getenv("WAYLAND_DISPLAY") || std::getenv("WAYLAND_SOCKET"))
            return GuiBackend::Wayland;
        return std::getenv("DISPLAY") ? GuiBackend::X11 : GuiBackend::Wayland;
    }();
    return selected;
#else
    return GuiBackend::Wayland;
#endif
}

inline bool gui_backend_x11() { return gui_backend() == GuiBackend::X11; }
} // namespace mine
