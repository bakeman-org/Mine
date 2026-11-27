/* SPDX-License-Identifier: MIT -- Darwin NX architecture table ABI. */
#pragma once
#include <stdint.h>
typedef int cpu_type_t;
typedef int cpu_subtype_t;
enum NXByteOrder { NX_UnknownByteOrder = 0, NX_LittleEndian = 1, NX_BigEndian = 2 };
typedef struct {
    const char *name;
    cpu_type_t cputype;
    cpu_subtype_t cpusubtype;
    enum NXByteOrder byteorder;
    const char *description;
} NXArchInfo;
#ifdef __cplusplus
extern "C" {
#endif
const NXArchInfo *NXGetLocalArchInfo(void);
const NXArchInfo *NXGetArchInfoFromName(const char *name);
const NXArchInfo *NXGetArchInfoFromCpuType(cpu_type_t cputype, cpu_subtype_t cpusubtype);
const NXArchInfo *NXGetAllArchInfos(void);
#ifdef __cplusplus
}
#endif
