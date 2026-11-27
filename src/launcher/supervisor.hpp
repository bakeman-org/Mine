// SPDX-License-Identifier: MIT
#pragma once
#include <cstddef>
#include <cstdint>
#include <functional>
#include <span>
namespace mine {
struct GuestRange {
    uint64_t start, end;
};
inline constexpr std::size_t guest_range_capacity = 4096;
bool guest_ranges_available();
bool replace_guest_ranges(std::span<const GuestRange>);
void *guest_ranges_for_fork();
void guest_ranges_fork_done(void *snapshot, bool child);
enum class Execution { Native, Translated };
int supervise(const std::function<int()> &child, int task_report_fd = -1,
              Execution execution = Execution::Native);
[[noreturn]] void run_replaced_guest(const std::function<int()> &entry,
                                     Execution execution = Execution::Native);
int darwin_errno(int);
} // namespace mine
