// SPDX-License-Identifier: MIT
// Launch diagnostics. Enabled with --verbose or MINE_VERBOSE, events go to
// standard error as JSON with elapsed seconds so application launch state is
// always observable.
#pragma once
#include "common.hpp"
#include <atomic>
#include <chrono>
#include <cstdio>

namespace mine {
inline std::atomic<bool> verbose_mode{false};

inline const std::chrono::steady_clock::time_point &verbose_start() {
    static const std::chrono::steady_clock::time_point start = std::chrono::steady_clock::now();
    return start;
}

inline void verbose_event(std::string_view stage, const std::string &message) {
    if (!verbose_mode.load(std::memory_order_relaxed)) return;
    const double seconds =
        std::chrono::duration<double>(std::chrono::steady_clock::now() - verbose_start()).count();
    std::fprintf(stderr, "{\"event\":\"launch\",\"elapsed\":%.3f,\"stage\":%s,\"message\":%s}\n",
                 seconds, json(stage).c_str(), json(message).c_str());
}
} // namespace mine
