/* SPDX-License-Identifier: MIT */
.text
.p2align 2
/* Darwin's arm64 stack probe is ___chkstk_darwin (three leading underscores in
 * assembly source, i.e. the C symbol __chkstk_darwin). The four-underscore
 * spelling below is the x86_64 image's symbol and is kept because it is already
 * referenced inside this runtime. Both probe the same stack and trap the same
 * way, so they share one implementation. */
.globl ___chkstk_darwin
___chkstk_darwin:
    b _mine_host_arm64_chkstk

.globl ____chkstk_darwin
____chkstk_darwin:
    b _mine_host_arm64_chkstk

.globl __tlv_bootstrap
__tlv_bootstrap:
    b _mine_host_arm64_tlv

.globl _dlopen
_dlopen:
    b _mine_host_arm64_dlopen

.globl dyld_stub_binder
dyld_stub_binder:
    /* The Mach-O stub helper pushed its stream offset and image cookie.
     * Preserve every application argument (including x8, SIMD and stack
     * arguments). The typed resolver only changes x16. */
    stp x29, x30, [sp, #-16]!
    adrp x16, _mine_host_arm64_resolve_stub@GOTPAGE
    ldr x16, [x16, _mine_host_arm64_resolve_stub@GOTPAGEOFF]
    blr x16
    ldp x29, x30, [sp], #16
    add sp, sp, #16
    br x16
