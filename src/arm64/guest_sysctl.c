/* SPDX-License-Identifier: MIT */
#include <errno.h>
#include <mach/machine.h>
#include <mine/sysctl_abi.h>
#include <string.h>

/* Feature bits describe the guest ISA. Topology and frequency still come
 * from the host queried by the shared Darwin sysctl implementation. */
extern int mine_host_arm64_hardware_value(int32_t, void *, size_t *);
int mine_arm64_hardware_value(int32_t key, void *out, size_t *length) {
    int value;
    switch (key) {
    case MINE_HARDWARE_CPU_TYPE: value = CPU_TYPE_ARM64; break;
    case MINE_HARDWARE_CPU_SUBTYPE: value = CPU_SUBTYPE_ARM64_ALL; break;
    case MINE_HARDWARE_CPU64: value = 1; break;
    // ARM64 Darwin user space uses 16 KiB pages; Go queries hw.pagesize to
    // size its arena mappings and must not get the host's 4 KiB geometry.
    case MINE_HARDWARE_PAGE_SIZE: value = 16384; break;
    case MINE_HARDWARE_AVX1: case MINE_HARDWARE_AVX2:
    case MINE_HARDWARE_SSE4_1: case MINE_HARDWARE_SSE4_2:
    case MINE_HARDWARE_BMI1: case MINE_HARDWARE_BMI2: case MINE_HARDWARE_AVX512F:
    case MINE_HARDWARE_FMA: case MINE_HARDWARE_POPCNT: case MINE_HARDWARE_AES:
        value = 0;
        break;
    default:
        return mine_host_arm64_hardware_value(key, out, length);
    }
    if (!length) return EFAULT;
    size_t capacity = out ? *length : 0;
    *length = sizeof(value);
    if (!out) return 0;
    if (capacity < sizeof(value)) return ENOMEM;
    memcpy(out, &value, sizeof(value));
    return 0;
}
