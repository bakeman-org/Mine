/* SPDX-License-Identifier: MIT */
.text
.p2align 2
.globl _setjmp, __setjmp, _sigsetjmp
_setjmp:
    mov w1, #1
    b _sigsetjmp
__setjmp:
    mov w1, #0
_sigsetjmp:
    stp x19, x20, [x0]
    stp x21, x22, [x0, #16]
    stp x23, x24, [x0, #32]
    stp x25, x26, [x0, #48]
    stp x27, x28, [x0, #64]
    stp x29, x30, [x0, #80]
    mov x9, sp
    str x9, [x0, #96]
    stp d8, d9, [x0, #112]
    stp d10, d11, [x0, #128]
    stp d12, d13, [x0, #144]
    stp d14, d15, [x0, #160]
    str w1, [x0, #180]
    cbz w1, Lcaptured
    stp x0, x30, [sp, #-16]!
    bl _mine_jump_save_mask
    ldp x0, x30, [sp], #16
Lcaptured:
    mov w0, #0
    ret

.globl _longjmp, __longjmp, _siglongjmp
_longjmp:
_siglongjmp:
    ldr w9, [x0, #180]
    cbz w9, Lrestore
    stp x0, x1, [sp, #-16]!
    bl _mine_jump_restore_mask
    ldp x0, x1, [sp], #16
__longjmp:
Lrestore:
    ldp x19, x20, [x0]
    ldp x21, x22, [x0, #16]
    ldp x23, x24, [x0, #32]
    ldp x25, x26, [x0, #48]
    ldp x27, x28, [x0, #64]
    ldp x29, x30, [x0, #80]
    ldr x9, [x0, #96]
    ldp d8, d9, [x0, #112]
    ldp d10, d11, [x0, #128]
    ldp d12, d13, [x0, #144]
    ldp d14, d15, [x0, #160]
    mov sp, x9
    cmp w1, #0
    csinc w0, w1, wzr, ne
    ret
