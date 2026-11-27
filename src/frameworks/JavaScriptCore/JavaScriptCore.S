/* SPDX-License-Identifier: MIT -- JavaScriptCore C ABI entry points. */
.text
#ifdef __arm64__
/* The ARM64 translator marshals the public C arguments at the bridge. */
.macro mine_jsc_export name
    .globl _\name
    .p2align 2
_\name:
    b _mine_host_jsc_\name
.endm
#define MINE_JSC_EXPORT(name) mine_jsc_export name
#include <mine/jsc_arm64_exports.inc>
#else
/* The public C functions and their C callbacks use the same SysV argument
 * registers and stack layout. A tail jump preserves both, including spills. */
#define MINE_JSC_EXPORT(name) .globl _##name ; .p2align 4 ; _##name: ; jmp _mine_host_jsc_##name
#include <mine/jsc_exports.inc>
#endif
#undef MINE_JSC_EXPORT

.section __TEXT,__const
.p2align 3
.globl _kJSClassDefinitionEmpty
_kJSClassDefinitionEmpty:
/* Public LP64 JSClassDefinition v0 with every field initialized to zero. */
.zero 128
