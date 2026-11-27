/* SPDX-License-Identifier: MIT -- x86_64/ARM64 Mach-O to Mine's typed OpenCL ICD bridge. */
.text
#ifdef __arm64__
.macro mine_opencl_export name
    .globl _\name
    .p2align 2
_\name:
    b _mine_host_opencl_\name
.endm
#define MINE_OPENCL_EXPORT(name) mine_opencl_export name
#else
#define MINE_OPENCL_EXPORT(name) .globl _##name ; _##name: ; jmp _mine_host_opencl_##name
#endif
#include <mine/opencl_exports.inc>
#undef MINE_OPENCL_EXPORT
