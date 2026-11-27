// SPDX-License-Identifier: MIT
#pragma once
#include "common.hpp"
#include <cstddef>
#include <cstdint>

namespace mine {
inline constexpr uintptr_t commpage_address = 0x00007fffffe00000ULL;
inline constexpr size_t commpage_size = 4096;

// Raw hardware/OS observations. Kept separate from the Darwin ABI projection so
// that OS-disabled extended state can be checked without executing instructions.
struct CommpageCpuState {
    uint32_t leaf1_ecx = 0, leaf1_edx = 0;
    uint32_t leaf7_ebx = 0, leaf7_ecx = 0, extended_edx = 0;
    uint64_t xcr0 = 0;
    uint32_t logical_cpus = 0;
    uint16_t cache_line = 0;
};
CommpageCpuState observe_commpage_cpu();
uint64_t commpage_cpu_capabilities(const CommpageCpuState &);
class CommpageAddressInUse final : public Error {
  public:
    CommpageAddressInUse();
};
// Process-lifetime, read-only and non-executable. Throws Error on an address
// collision or failed mapping, never replaces an existing mapping.
void initialize_commpage();
} // namespace mine
