/* SPDX-License-Identifier: MIT -- scalar/C-record register ABI as Mine's existing Cocoa forwarder. */
#include "MineInvocationFrame.h"
.text
.p2align 4
.private_extern _mineInvocationCall
_mineInvocationCall:
    .cfi_startproc
    pushq %rbp
    .cfi_def_cfa_offset 16
    .cfi_offset %rbp,-16
    movq %rsp,%rbp
    .cfi_def_cfa_register %rbp
    pushq %rbx
    .cfi_offset %rbx,-24
    pushq %r12
    .cfi_offset %r12,-32
    movq %rdi,%r12
    movq %rsi,%rbx
    movq MINE_INVOKE_STACK_BYTES(%rbx),%rax
    addq $15,%rax
    andq $-16,%rax
    subq %rax,%rsp
    movq MINE_INVOKE_STACK(%rbx),%rsi
    movq %rsp,%rdi
    movq MINE_INVOKE_STACK_BYTES(%rbx),%rcx
    shrq $3,%rcx
    rep movsq
    movdqu 48(%rbx),%xmm0
    movdqu 64(%rbx),%xmm1
    movdqu 80(%rbx),%xmm2
    movdqu 96(%rbx),%xmm3
    movdqu 112(%rbx),%xmm4
    movdqu 128(%rbx),%xmm5
    movdqu 144(%rbx),%xmm6
    movdqu 160(%rbx),%xmm7
    movq 0(%rbx),%rdi
    movq 8(%rbx),%rsi
    movq 16(%rbx),%rdx
    movq 24(%rbx),%rcx
    movq 32(%rbx),%r8
    movq 40(%rbx),%r9
    callq *%r12
    movq %rax,MINE_INVOKE_GPR_RESULT(%rbx)
    movq %rdx,MINE_INVOKE_GPR_RESULT+8(%rbx)
    movdqu %xmm0,MINE_INVOKE_VECTOR_RESULT(%rbx)
    movdqu %xmm1,MINE_INVOKE_VECTOR_RESULT+16(%rbx)
    leaq -16(%rbp),%rsp
    popq %r12
    popq %rbx
    popq %rbp
    .cfi_def_cfa %rsp,8
    retq
    .cfi_endproc
.subsections_via_symbols
