/* SPDX-License-Identifier: MIT -- calls and forwarding for Apple AArch64. */
#include "MineInvocationFrame.h"

.text
.p2align 2
.private_extern _mineInvocationCall
_mineInvocationCall:
    .cfi_startproc
    stp x29, x30, [sp, #-16]!
    .cfi_def_cfa_offset 16
    .cfi_offset w29, -16
    .cfi_offset w30, -8
    mov x29, sp
    .cfi_def_cfa w29, 16
    stp x20, x19, [sp, #-16]!
    .cfi_offset w19, -24
    .cfi_offset w20, -32
    mov x19, x0
    mov x20, x1
    ldr x2, [x20, #MINE_INVOKE_STACK_BYTES]
    cbz x2, 1f
    add x9, x2, #15
    and x9, x9, #-16
    sub sp, sp, x9
    mov x0, sp
    ldr x1, [x20, #MINE_INVOKE_STACK]
    bl _memcpy
1:
    ldp x0, x1, [x20]
    ldp x2, x3, [x20, #16]
    ldp x4, x5, [x20, #32]
    ldp x6, x7, [x20, #48]
    ldr x8, [x20, #MINE_INVOKE_INDIRECT_RESULT]
    ldp q0, q1, [x20, #MINE_INVOKE_VECTORS]
    ldp q2, q3, [x20, #(MINE_INVOKE_VECTORS + 32)]
    ldp q4, q5, [x20, #(MINE_INVOKE_VECTORS + 64)]
    ldp q6, q7, [x20, #(MINE_INVOKE_VECTORS + 96)]
    blr x19
    stp x0, x1, [x20, #MINE_INVOKE_GPR_RESULT]
    stp q0, q1, [x20, #MINE_INVOKE_VECTOR_RESULT]
    stp q2, q3, [x20, #(MINE_INVOKE_VECTOR_RESULT + 32)]
    sub sp, x29, #16
    ldp x20, x19, [sp], #16
    ldp x29, x30, [sp], #16
    ret
    .cfi_endproc

.macro CAPTURE
    stp x29, x30, [sp, #-16]!
    .cfi_def_cfa_offset 16
    .cfi_offset w29, -16
    .cfi_offset w30, -8
    mov x29, sp
    .cfi_def_cfa w29, 16
    sub sp, sp, #MINE_INVOKE_FRAME_SIZE
    stp x0, x1, [sp]
    stp x2, x3, [sp, #16]
    stp x4, x5, [sp, #32]
    stp x6, x7, [sp, #48]
    str x8, [sp, #MINE_INVOKE_INDIRECT_RESULT]
    stp q0, q1, [sp, #MINE_INVOKE_VECTORS]
    stp q2, q3, [sp, #(MINE_INVOKE_VECTORS + 32)]
    stp q4, q5, [sp, #(MINE_INVOKE_VECTORS + 64)]
    stp q6, q7, [sp, #(MINE_INVOKE_VECTORS + 96)]
.endmacro

.p2align 2
.private_extern _mineCocoaForward
_mineCocoaForward:
    .cfi_startproc
    CAPTURE
    mov x2, sp
    add x3, x29, #16
    mov w4, #0
    bl _mineCocoaDispatch
    cbz x0, 1f
    ldr x1, [sp, #8]
    ldp x2, x3, [sp, #16]
    ldp x4, x5, [sp, #32]
    ldp x6, x7, [sp, #48]
    ldr x8, [sp, #MINE_INVOKE_INDIRECT_RESULT]
    ldp q0, q1, [sp, #MINE_INVOKE_VECTORS]
    ldp q2, q3, [sp, #(MINE_INVOKE_VECTORS + 32)]
    ldp q4, q5, [sp, #(MINE_INVOKE_VECTORS + 64)]
    ldp q6, q7, [sp, #(MINE_INVOKE_VECTORS + 96)]
    mov sp, x29
    ldp x29, x30, [sp], #16
    b _objc_msgSend
1:
    ldp x0, x1, [sp, #MINE_INVOKE_GPR_RESULT]
    ldp q0, q1, [sp, #MINE_INVOKE_VECTOR_RESULT]
    ldp q2, q3, [sp, #(MINE_INVOKE_VECTOR_RESULT + 32)]
    mov sp, x29
    ldp x29, x30, [sp], #16
    ret
    .cfi_endproc

.p2align 2
.private_extern _mineXPCBlockCapture
_mineXPCBlockCapture:
    .cfi_startproc
    CAPTURE
    add x2, x29, #16
    str x2, [sp, #MINE_INVOKE_STACK]
    mov x1, sp
    bl _mineXPCHandleBlockFrame
    mov sp, x29
    ldp x29, x30, [sp], #16
    ret
    .cfi_endproc

.subsections_via_symbols
