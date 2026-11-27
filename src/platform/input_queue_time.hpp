#pragma once

#include <algorithm>
#include <array>
#include <cstdint>
#include <limits>

namespace mine::input_time {
struct Source {
    // Low two bits identify the lane (pointer, keyboard, locked relative).
    // The remaining bits change whenever its protocol object is rebound.
    uint64_t id = 0, tick = 0;
    double delta(Source older) const {
        if (id != older.id || !id) return -1;
        if ((id & 3) == 3) {
            if (tick < older.tick) return -1;
            return double(tick - older.tick) * 1e-6;
        }
        const auto ms = uint32_t(tick - older.tick);
        return ms <= INT32_MAX ? double(ms) * 1e-3 : -1;
    }
};

struct Receipt { double before, boot, raw, after; };

struct Anchor {
    Source wire;
    double raw = 0, monoOrigin = 0, rawOrigin = 0, elapsed = 0;
    double estimate(Source next, double received, const Receipt &now, double earliest) {
        // Project local MONOTONIC back only over callback -> dequeue. The RAW
        // estimate is kept independently, so local clock slew cannot by itself
        // masquerade as extra latency when the source follows either clock.
        const double atMono = (now.before + (now.after - now.before) * .5) - (now.raw - received);
        const double delta = next.delta(wire);
        if (delta < 0 || delta > received - earliest + .001 ||
            ((next.id & 3) != 3 && received - raw >= double(INT32_MAX) * .001)) {
            elapsed = 0; monoOrigin = atMono; rawOrigin = received;
        } else {
            elapsed += delta;
            rawOrigin = std::min(rawOrigin, received - elapsed);
            monoOrigin = std::min(monoOrigin, atMono - elapsed);
        }
        wire = next; raw = received;
        const double age = std::max(0.0, std::min(received - elapsed - rawOrigin,
                                                  atMono - elapsed - monoOrigin));
        return received - age;
    }
};

struct QueueTime {
    std::array<Anchor,4> anchors{};
    double last = 0, born = 0, sleepLo = 0, sleepHi = 0;
    bool calibrated = false;

    // Called once per newly exposed FIFO batch, never on intermediate pops.
    // A zero timestamp on an internal notification remains its original sentinel.
    template<class Events>
    void prepare(Events &events, const Receipt &now) {
        const double lo = now.boot - now.after, hi = now.boot - now.before;
        const bool resumed = calibrated && (lo > sleepHi + .001 || hi < sleepLo - .001);
        sleepLo = lo; sleepHi = hi; calibrated = true;
        if (resumed) anchors = {};
        for (auto &e : events) if (e.wire.id && !resumed) {
            auto &a = anchors[e.wire.id & 3];
            e.time = a.estimate(e.wire, e.time, now, born);
        }
        // Within a batch the tightest later observation can also improve
        // earlier events of the same source, before they reach guest code.
        struct Next { Source wire; double time = 0; };
        std::array<Next,4> next{};
        double ceiling = std::numeric_limits<double>::infinity();
        for (auto it = events.rbegin(); it != events.rend(); ++it) {
            auto &e = *it;
            if (!e.time) continue;
            if (e.wire.id) {
                auto &n = next[e.wire.id & 3];
                const double dt = n.wire.delta(e.wire);
                if (!resumed && dt >= 0 && dt <= n.time - born + .001)
                    e.time = std::min(e.time, n.time - dt);
                n = {e.wire,e.time};
                ceiling = e.time;
            } else {
                // Focus transfer and other untimed metadata may lead the button
                // that caused them. They need no earlier independent origin.
                e.time = std::min(e.time, ceiling);
            }
        }
    }
};
} // namespace mine::input_time
