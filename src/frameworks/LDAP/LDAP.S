/* SPDX-License-Identifier: MIT -- OpenLDAP guest C ABI entry points. */
.text
#ifdef __arm64__
.macro mine_ldap_export name
    .globl _\name
    .p2align 2
_\name:
    b _mine_host_ldap_\name
.endm
#define MINE_LDAP_EXPORT(name) mine_ldap_export name
#include <mine/ldap_arm64_exports.inc>
#else
/* The SysV call ABI also preserves the register count for BER varargs. */
#define MINE_LDAP_EXPORT(name) .globl _##name ; .p2align 4 ; _##name: ; jmp _mine_host_ldap_##name
#include <mine/ldap_exports.inc>
#endif
#undef MINE_LDAP_EXPORT
