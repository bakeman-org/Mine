# SPDX-License-Identifier: MIT
.text
.globl mine_tlv_thunk
.type mine_tlv_thunk,@function
mine_tlv_thunk:
    pushq %rcx
    pushq %rdx
    pushq %rsi
    pushq %rdi
    pushq %r8
    pushq %r9
    pushq %r10
    pushq %r11
    subq $520, %rsp
    fxsave64 (%rsp)
    call mine_tlv_resolve
    fxrstor64 (%rsp)
    addq $520, %rsp
    popq %r11
    popq %r10
    popq %r9
    popq %r8
    popq %rdi
    popq %rsi
    popq %rdx
    popq %rcx
    ret
.size mine_tlv_thunk,.-mine_tlv_thunk
.section .note.GNU-stack,"",@progbits
