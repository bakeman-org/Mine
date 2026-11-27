/* SPDX-License-Identifier: MIT */
#ifndef MINE_MACHO_LOADER_H
#define MINE_MACHO_LOADER_H
#include <stdint.h>
typedef int cpu_type_t;
typedef int cpu_subtype_t;
struct mach_header {
    uint32_t magic;
    int32_t cputype, cpusubtype;
    uint32_t filetype, ncmds, sizeofcmds, flags;
};
struct mach_header_64 {
    uint32_t magic;
    int32_t cputype, cpusubtype;
    uint32_t filetype, ncmds, sizeofcmds, flags, reserved;
};
struct load_command {
    uint32_t cmd, cmdsize;
};
struct segment_command {
    uint32_t cmd, cmdsize;
    char segname[16];
    uint32_t vmaddr, vmsize, fileoff, filesize;
    int32_t maxprot, initprot;
    uint32_t nsects, flags;
};
struct section {
    char sectname[16], segname[16];
    uint32_t addr, size, offset, align, reloff, nreloc, flags, reserved1, reserved2;
};
struct segment_command_64 {
    uint32_t cmd, cmdsize;
    char segname[16];
    uint64_t vmaddr, vmsize, fileoff, filesize;
    int32_t maxprot, initprot;
    uint32_t nsects, flags;
};
struct section_64 {
    char sectname[16], segname[16];
    uint64_t addr, size;
    uint32_t offset, align, reloff, nreloc, flags, reserved1, reserved2, reserved3;
};
struct symtab_command {
    uint32_t cmd, cmdsize, symoff, nsyms, stroff, strsize;
};
union lc_str {
    uint32_t offset;
};
struct dylib {
    union lc_str name;
    uint32_t timestamp, current_version, compatibility_version;
};
struct dylib_command {
    uint32_t cmd, cmdsize;
    struct dylib dylib;
};
#define MH_MAGIC 0xfeedface
#define MH_CIGAM 0xcefaedfe
#define MH_MAGIC_64 0xfeedfacf
#define MH_CIGAM_64 0xcffaedfe
#define MH_OBJECT 1
#define MH_EXECUTE 2
#define MH_DYLIB 6
#define MH_BUNDLE 8
#define MH_DYLDLINK 4
#define MH_PIE 0x200000
#define MH_DYLIB_IN_CACHE 0x80000000
#define LC_REQ_DYLD 0x80000000
#define LC_LOAD_DYLIB 0xc
#define LC_LOAD_WEAK_DYLIB (0x18 | LC_REQ_DYLD)
#define LC_REEXPORT_DYLIB (0x1f | LC_REQ_DYLD)
#define LC_LOAD_UPWARD_DYLIB (0x23 | LC_REQ_DYLD)
#define LC_SEGMENT 1
#define LC_SYMTAB 2
#define LC_SEGMENT_64 0x19
#define LC_VERSION_MIN_MACOSX 0x24
#define LC_BUILD_VERSION 0x32
#define PLATFORM_MACOS 1
struct version_min_command {
    uint32_t cmd, cmdsize, version, sdk;
};
struct build_version_command {
    uint32_t cmd, cmdsize, platform, minos, sdk, ntools;
};
#define SEG_TEXT "__TEXT"
#define SEG_DATA "__DATA"
#define SEG_LINKEDIT "__LINKEDIT"
#define SEG_OBJC "__OBJC"
#define SECTION_TYPE 0xff
#define S_REGULAR 0
#endif
