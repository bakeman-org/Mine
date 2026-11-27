// SPDX-License-Identifier: MIT
// Place in tests/loader: exercise the real supervisor without copying its range algorithm.
#include "../../src/launcher/supervisor.cpp"
#include <array>
#include <limits>
#include <random>
#include <thread>
#include <vector>
int main() {
    using namespace mine;
    GuestRanges storage;
    shared = &storage;
    std::mt19937_64 random(0x6373a401);
    unsigned long long queries = 0;
    auto verify = [&](const std::vector<GuestRange> &r, const std::vector<uint64_t> &points) {
        if (!replace_guest_ranges(r))
            std::abort();
        auto &s = storage.snapshots[storage.active.load()];
        for (unsigned i = 0; i < s.count; i++) {
            if (s.ranges[i].start >= s.ranges[i].end ||
                (i && s.ranges[i - 1].end >= s.ranges[i].start))
                std::abort();
        }
        for (auto p : points) {
            bool expected = false;
            for (auto v : r)
                if (p >= v.start && p < v.end)
                    expected = true;
            if (is_guest(p) != expected) {
                std::cerr << "union mismatch at " << p << "\n";
                std::abort();
            }
            ++queries;
        }
    };
    const uint64_t top = std::numeric_limits<uint64_t>::max();
    verify({}, {0, 1, top});
    verify({{8, 10}, {0, 1}, {10, 12}, {4, 4}, {9, 7}, {top - 2, top}, {top, 0}},
           {0, 1, 7, 8, 9, 10, 11, 12, top - 3, top - 2, top - 1, top});
    for (unsigned round = 0; round < 1000; round++) {
        std::vector<GuestRange> r;
        std::vector<uint64_t> points{0, top};
        for (unsigned i = 0, n = random() % 128; i < n; i++) {
            uint64_t start = random() % 4096, end = start + (random() % 64);
            if (random() % 13 == 0)
                std::swap(start, end);
            r.push_back({start, end});
            for (auto p : {start, end}) {
                points.push_back(p);
                if (p)
                    points.push_back(p - 1);
                if (p < top)
                    points.push_back(p + 1);
            }
        }
        for (unsigned i = 0; i < 128; i++)
            points.push_back(random() % 8192);
        std::shuffle(r.begin(), r.end(), random);
        verify(r, points);
    }
    // Pin one real snapshot as the parent reader would. Serialized publishers
    // must reuse the other two buffers without touching the pinned contents.
    replace_guest_ranges(std::array<GuestRange, 2>{{{0, 64}, {1000, 1007}}});
    unsigned pinned = storage.active.load();
    storage.reader.store(pinned);
    auto retained = storage.snapshots[pinned];
    for (unsigned i = 0; i < 1000; i++) {
        std::array<GuestRange, 2> next{{{2000 + i * 8, 2007 + i * 8}, {0, 64}}};
        if (!replace_guest_ranges(next) || storage.active.load() == pinned)
            std::abort();
        const auto &held = storage.snapshots[pinned];
        if (held.count != retained.count)
            std::abort();
        for (unsigned j = 0; j < held.count; j++)
            if (held.ranges[j].start != retained.ranges[j].start ||
                held.ranges[j].end != retained.ranges[j].end)
                std::abort();
    }
    storage.reader.store(3);
    std::vector<GuestRange> full;
    for (unsigned i = 0; i < guest_range_capacity; i++)
        full.push_back({uint64_t(i) * 4, uint64_t(i) * 4 + 2});
    verify(full, {0, 1, 2, 16381, 16382, 16383});
    full.push_back({1, 2});
    unsigned activeBeforeFailure = storage.active.load();
    if (replace_guest_ranges(full) || storage.active.load() != activeBeforeFailure ||
        !is_guest(0) || is_guest(2))
        std::abort();
    replace_guest_ranges(std::array<GuestRange, 2>{{{0, 64}, {1000, 1007}}});
    std::atomic<bool> done = false;
    std::thread writer([&] {
        for (unsigned i = 0; i < 100000; i++) {
            std::array<GuestRange, 2> ranges{{{1000 + (i % 16) * 8, 1007 + (i % 16) * 8}, {0, 64}}};
            if (!replace_guest_ranges(ranges))
                std::abort();
        }
        done = true;
    });
    unsigned stress = 0;
    while (!done || stress < 100000) {
        if (!is_guest(10) || is_guest(255) || is_guest(top) || is_guest(64))
            std::abort();
        stress++;
    }
    writer.join();
    shared = nullptr;
    std::cout
        << "range-union-oracle:" << queries
        << " independent boundary/random queries; capacity/invalid/overlap/adjacent/maxuint64 "
           "preserved; pinned-publications=1000; concurrent-publications=100000 reader-checks="
        << stress << "\n";
}
