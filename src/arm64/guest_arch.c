/* SPDX-License-Identifier: MIT -- ARM64 Darwin architecture table.
 *
 * Breakpad's breakpadUtilities.dylib and other introspection code resolve
 * NXGetArchInfoFromCpuType() out of libSystem. src/system/posix_abi.c owns this
 * table for x86_64; that file also redefines access(), chdir(), getentropy() and
 * pthread_atfork(), which the ARM runtime already provides from guest_*.c, so
 * the table is reproduced here rather than pulling in the whole translation unit.
 *
 * The values are the public Darwin constants (cpu types, endianness and
 * descriptions); the "local" entry is the guest's declared machine from
 * mine_guest_identity_profile(), not the host's.
 */
#include <mach-o/arch.h>
#include <stddef.h>
#include <string.h>
#include <mine/guest_identity.h>

static const NXArchInfo mine_arch_infos[] = {
    {"any",       -1,          -1, NX_LittleEndian, "This is the mask of all architectures"},
    {"x86_64",    0x01000007,   3, NX_LittleEndian, "Intel x86-64"},
    {"arm64",     0x0100000C,   0, NX_LittleEndian, "ARM64"},
    {"x86_64h",   0x01000007,   8, NX_LittleEndian, "Intel x86-64h Haswell"},
    {"i386",      7,            3, NX_LittleEndian, "Intel 386"},
    {"arm",       12,           0, NX_LittleEndian, "ARM"},
    {"ppc",       18,           0, NX_BigEndian,    "PowerPC"},
    {"ppc64",     0x01000012,   0, NX_BigEndian,    "PowerPC 64-bit"},
    {0, 0, 0, NX_UnknownByteOrder, 0}
};

const NXArchInfo *NXGetAllArchInfos(void) {
    return mine_arch_infos;
}

const NXArchInfo *NXGetArchInfoFromName(const char *name) {
    if (!name) return NULL;
    for (const NXArchInfo *it = mine_arch_infos; it->name; ++it)
        if (!strcmp(it->name, name)) return it;
    return NULL;
}

const NXArchInfo *NXGetArchInfoFromCpuType(cpu_type_t cputype, cpu_subtype_t cpusubtype) {
    /* A subtype of -1 matches any subtype of the requested type, which is how
     * callers ask for "any x86_64 image". The high byte carries capability
     * flags (for example CPU_SUBTYPE_LIB64), so it is masked off. */
    const cpu_subtype_t wanted = cpusubtype & ~(cpu_subtype_t)0xff000000;
    for (const NXArchInfo *it = mine_arch_infos; it->name; ++it) {
        if (it->cputype != cputype) continue;
        if (cpusubtype == -1 || (it->cpusubtype & ~(cpu_subtype_t)0xff000000) == wanted)
            return it;
    }
    return NULL;
}

const NXArchInfo *NXGetLocalArchInfo(void) {
    const struct mine_guest_identity *profile = mine_guest_identity_profile();
    const NXArchInfo *match = NXGetArchInfoFromName(profile->machine);
    return match ? match : &mine_arch_infos[1];
}
