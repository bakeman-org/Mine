// SPDX-License-Identifier: MIT
// Launch diagnostics. Enabled with --verbose or MINE_VERBOSE, events go to
// standard error as one JSON object per line carrying elapsed seconds, the
// emitting source file and line, a stage tag and a free-form message.
//
// Recent events are also mirrored into a fixed-size, pre-formatted ring buffer
// so the host crash reporter (src/launcher/crash_report.cpp) can dump the last
// launch steps from a signal handler without allocating or locking.
#pragma once
#include "common.hpp"
#include <atomic>
#include <chrono>
#include <cstdio>
#include <cstring>

namespace mine {
inline std::atomic<bool> verbose_mode{false};

inline const std::chrono::steady_clock::time_point &verbose_start() {
    static const std::chrono::steady_clock::time_point start = std::chrono::steady_clock::now();
    return start;
}

inline double verbose_elapsed() {
    return std::chrono::duration<double>(std::chrono::steady_clock::now() - verbose_start()).count();
}

inline bool verbose_enabled() { return verbose_mode.load(std::memory_order_relaxed); }

// Crash context ring buffer. Entries are written as complete JSON lines by the
// emitting thread and read (possibly torn) by the crash handler, which only
// needs a best-effort tail of what the process was doing when it died.
inline constexpr unsigned verbose_ring_capacity = 128;
inline constexpr unsigned verbose_ring_record = 512;
struct VerboseRingEntry {
    std::atomic<unsigned> sequence{0};
    char text[verbose_ring_record]{};
};
inline VerboseRingEntry verbose_ring[verbose_ring_capacity];
inline std::atomic<unsigned> verbose_ring_cursor{0};

inline void verbose_remember(const char *line, std::size_t length) {
    if (length == 0 || length >= verbose_ring_record) return;
    const unsigned slot =
        verbose_ring_cursor.fetch_add(1, std::memory_order_relaxed) % verbose_ring_capacity;
    VerboseRingEntry &entry = verbose_ring[slot];
    const unsigned sequence = entry.sequence.load(std::memory_order_relaxed);
    // Odd sequence marks a record being rewritten; readers skip those.
    entry.sequence.store(sequence + 1, std::memory_order_relaxed);
    std::memcpy(entry.text, line, length);
    entry.text[length] = '\0';
    entry.sequence.store(sequence + 2, std::memory_order_release);
}

inline void verbose_log(const char *file, int line, std::string_view stage,
                        const std::string &message) {
    if (!verbose_mode.load(std::memory_order_relaxed)) return;
    char record[verbose_ring_record];
    const int written =
        std::snprintf(record, sizeof record,
                      "{\"event\":\"launch\",\"elapsed\":%.3f,\"file\":%s,\"line\":%d,"
                      "\"stage\":%s,\"message\":%s}",
                      verbose_elapsed(), json(file).c_str(), line, json(stage).c_str(),
                      json(message).c_str());
    if (written <= 0) return;
    const std::size_t length =
        static_cast<std::size_t>(written) < sizeof record ? static_cast<std::size_t>(written)
                                                          : sizeof record - 1;
    std::fwrite(record, 1, length, stderr);
    std::fputc('\n', stderr);
    std::fflush(stderr);
    verbose_remember(record, length);
}
} // namespace mine

// Every call site automatically records the emitting file and line so crash
// reports and verbose traces can be correlated with the exact source location.
#define verbose_event(stage, message) ::mine::verbose_log(__FILE__, __LINE__, (stage), (message))
