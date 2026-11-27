// SPDX-License-Identifier: MIT
// Independently written Mine implementation of the published Darwin x86_64
// commpage data ABI. ABI references and their licenses are in SOURCES.md.
#include "commpage.hpp"
#include <algorithm>
#include <cerrno>
#include <cpuid.h>
#include <cstring>
#include <limits>
#include <mutex>
#include <sys/mman.h>
#include <unistd.h>

namespace mine {
namespace {
constexpr bool has(uint32_t value, unsigned bit) { return (value & (uint32_t{1} << bit)) != 0; }
template<class T> void put(void *page, size_t offset, T value) {
    std::memcpy(static_cast<char *>(page) + offset, &value, sizeof value);
}
[[noreturn]] void mapping_error(const char *operation, int error) {
    throw Error("commpage_mapping", std::string(operation) + ": " + std::strerror(error), "system");
}
}

CommpageCpuState observe_commpage_cpu() {
    CommpageCpuState cpu;
    unsigned a = 0, b = 0, c = 0, d = 0;
    if (__get_cpuid(1, &a, &b, &c, &d)) {
        cpu.leaf1_ecx = c;
        cpu.leaf1_edx = d;
        if (has(d, 19)) cpu.cache_line = ((b >> 8) & 255) * 8;
        // XGETBV itself is illegal unless the OS has enabled XSAVE. In
        // particular CPUID.AVX alone is not permission to execute AVX code.
        if (has(c, 26) && has(c, 27)) {
            unsigned lo = 0, hi = 0;
            asm volatile("xgetbv" : "=a"(lo), "=d"(hi) : "c"(0));
            cpu.xcr0 = (uint64_t(hi) << 32) | lo;
        }
    }
    if (__get_cpuid_count(7, 0, &a, &b, &c, &d)) {
        cpu.leaf7_ebx = b;
        cpu.leaf7_ecx = c;
    }
    if (__get_cpuid(0x80000001, &a, &b, &c, &d)) cpu.extended_edx = d;
    const long count = ::sysconf(_SC_NPROCESSORS_CONF);
    if (count <= 0 || uint64_t(count) > std::numeric_limits<uint32_t>::max())
        throw Error("commpage_cpu_count", "cannot obtain the host logical CPU count", "system");
    cpu.logical_cpus = static_cast<uint32_t>(count);
    return cpu;
}

uint64_t commpage_cpu_capabilities(const CommpageCpuState &cpu) {
    const auto c = cpu.leaf1_ecx, d = cpu.leaf1_edx;
    const auto b7 = cpu.leaf7_ebx, c7 = cpu.leaf7_ecx;
    uint64_t result = uint64_t(std::min(cpu.logical_cpus, 255u)) << 16;
    if (has(d, 23)) result |= 1ULL << 0; // MMX
    if (has(d, 25)) result |= 1ULL << 1; // SSE
    if (has(d, 26)) result |= 1ULL << 2; // SSE2
    if (has(c, 0))  result |= 1ULL << 3; // SSE3
    if (cpu.cache_line == 32)  result |= 1ULL << 4;
    if (cpu.cache_line == 64)  result |= 1ULL << 5;
    if (cpu.cache_line == 128) result |= 1ULL << 6;
    if (has(c, 9))  result |= 1ULL << 8; // SSSE3
    if (has(cpu.extended_edx, 29)) result |= 1ULL << 9;
    if (has(c, 19)) result |= 1ULL << 10;
    if (has(c, 20)) result |= 1ULL << 11;
    if (has(c, 25)) result |= 1ULL << 12; // AES
    if (cpu.logical_cpus == 1) result |= 1ULL << 15;
    if (has(c, 30)) result |= 1ULL << 25; // RDRAND
    if (has(b7, 9)) result |= 1ULL << 27; // ERMS
    if (has(b7, 3)) result |= 1ULL << 30; // BMI1
    if (has(b7, 8)) result |= 1ULL << 31; // BMI2
    if (has(b7, 19)) result |= 1ULL << 34; // ADX
    if (has(b7, 18)) result |= 1ULL << 35; // RDSEED
    const bool avx = has(c, 26) && has(c, 27) && has(c, 28) && (cpu.xcr0 & 6) == 6;
    if (avx) {
        result |= 1ULL << 24;
        if (has(c, 29)) result |= 1ULL << 26; // F16C
        if (has(c, 12)) result |= 1ULL << 28; // FMA
        if (has(b7, 5)) result |= 1ULL << 29; // AVX2
        if (has(c7, 9)) result |= 1ULL << 45; // VAES
        if (has(c7, 10)) result |= 1ULL << 46; // VPCLMULQDQ
    }
    const bool avx512 = avx && has(b7, 16) && (cpu.xcr0 & 0xe6) == 0xe6;
    if (avx512) {
        result |= 1ULL << 38;
        if (has(b7, 28)) result |= 1ULL << 39; // CD
        if (has(b7, 17)) result |= 1ULL << 40; // DQ
        if (has(b7, 30)) result |= 1ULL << 41; // BW
        if (has(b7, 21)) result |= 1ULL << 42; // IFMA
        if (has(c7, 1))  result |= 1ULL << 43; // VBMI
        if (has(b7, 31)) result |= 1ULL << 44; // VL
        if (has(c7, 11)) result |= 1ULL << 47; // VNNI
        if (has(c7, 12)) result |= 1ULL << 48; // BITALG
        if (has(c7, 14)) result |= 1ULL << 49; // VPOPCNTDQ
    }
    // No invented Darwin GS-TLS, CPU-family, Rosetta, MPX, SGX, TSX or
    // time-scaling capabilities. Some require an OS service, not just CPUID.
    return result;
}

CommpageAddressInUse::CommpageAddressInUse()
    : Error("commpage_mapping", std::string("cannot reserve Darwin commpage: ") + std::strerror(EEXIST), "system") {}

void initialize_commpage() {
    static std::once_flag once;
    std::call_once(once, [] {
        if (::sysconf(_SC_PAGESIZE) != static_cast<long>(commpage_size))
            throw Error("commpage_page_size", "x86_64 commpage requires a 4096-byte host page", "unsupported");
        const auto cpu = observe_commpage_cpu();
        const uint64_t capabilities = commpage_cpu_capabilities(cpu);
        void *expected = reinterpret_cast<void *>(commpage_address);
        void *page = ::mmap(expected, commpage_size, PROT_READ | PROT_WRITE,
                            MAP_PRIVATE | MAP_ANONYMOUS | MAP_FIXED_NOREPLACE, -1, 0);
        if (page == MAP_FAILED) {
            if (errno == EEXIST) throw CommpageAddressInUse();
            mapping_error("cannot reserve Darwin commpage", errno);
        }
        if (page != expected) {
            // Old Linux kernels can ignore an unknown mmap flag. A returned
            // hint elsewhere is not a commpage and must not be accepted.
            ::munmap(page, commpage_size);
            mapping_error("kernel did not honor commpage address", ENOTSUP);
        }
        std::memcpy(page, "commpage 64-bit", 15);
        put<uint64_t>(page, 0x10, capabilities);
        put<uint16_t>(page, 0x1e, 14); // published data-layout revision
        put<uint32_t>(page, 0x20, static_cast<uint32_t>(capabilities));
        put<uint16_t>(page, 0x26, cpu.cache_line);
        const long active = ::sysconf(_SC_NPROCESSORS_ONLN);
        if (active > 0) put<uint8_t>(page, 0x34, static_cast<uint8_t>(std::min(active, 255L)));
        put<uint8_t>(page, 0x36, static_cast<uint8_t>(std::min(cpu.logical_cpus, 255u)));
        const long pages = ::sysconf(_SC_PHYS_PAGES);
        if (pages > 0 && uint64_t(pages) <= UINT64_MAX / commpage_size)
            put<uint64_t>(page, 0x38, uint64_t(pages) * commpage_size);
        put<uint8_t>(page, 0x4d, 12);
        put<uint8_t>(page, 0x4e, 12);
        // Dynamic time generations deliberately remain zero (not valid).
        // Mine's mach_absolute_time/clock APIs use the existing host-clock
        // bridge; direct XNU TSC/timeofday readers are not implemented here.
        if (::mprotect(page, commpage_size, PROT_READ) != 0) {
            const int error = errno;
            ::munmap(page, commpage_size);
            mapping_error("cannot make Darwin commpage read-only", error);
        }
        // Intentionally process-lifetime, including across fork. It is not an
        // image mapping and unloading a Loader must not invalidate other users.
    });
}
} // namespace mine
