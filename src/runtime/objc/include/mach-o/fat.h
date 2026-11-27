/* SPDX-License-Identifier: MIT */
#ifndef MINE_MACHO_FAT_H
#define MINE_MACHO_FAT_H
#include <mach-o/loader.h>
#include <stdint.h>
#define FAT_MAGIC 0xcafebabe
#define FAT_CIGAM 0xbebafeca
#define FAT_MAGIC_64 0xcafebabf
#define FAT_CIGAM_64 0xbfbafeca
#define CPU_TYPE_X86 7
#define CPU_TYPE_X86_64 0x01000007
struct fat_header {
    uint32_t magic, nfat_arch;
};
struct fat_arch {
    int32_t cputype, cpusubtype;
    uint32_t offset, size, align;
};
struct fat_arch_64 {
    int32_t cputype, cpusubtype;
    uint64_t offset, size;
    uint32_t align, reserved;
};
static inline uint32_t OSSwapBigToHostInt32(uint32_t value) {
    return __builtin_bswap32(value);
}
#endif
