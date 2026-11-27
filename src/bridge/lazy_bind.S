# SPDX-License-Identifier: MIT
# The guest helper pushed its bytecode offset and per-image address above the
# original return PC. Forward all argument registers, including variadic %al.
.text
.macro STUB name, vec, width, move
.globl mine_stub_\name
.type mine_stub_\name,@function
mine_stub_\name:
    pushq %rbp
    movq %rsp, %rbp
    pushq %rax
    pushq %rdi
    pushq %rsi
    pushq %rdx
    pushq %rcx
    pushq %r8
    pushq %r9
    pushq %r10
    andq $-16, %rsp
    subq $(8 * \width), %rsp
    .irp n,0,1,2,3,4,5,6,7
    \move %\vec\n, (\n * \width)(%rsp)
    .endr
    movq 8(%rbp), %rdi
    movq 16(%rbp), %rsi
    call mine_resolve_stub
    movq %rax, %r11
    .irp n,0,1,2,3,4,5,6,7
    \move (\n * \width)(%rsp), %\vec\n
    .endr
    leaq -64(%rbp), %rsp
    popq %r10
    popq %r9
    popq %r8
    popq %rcx
    popq %rdx
    popq %rsi
    popq %rdi
    popq %rax
    popq %rbp
    addq $16, %rsp
    jmp *%r11
.size mine_stub_\name,.-mine_stub_\name
.endm
STUB sse,xmm,16,movdqu
STUB avx,ymm,32,vmovdqu
STUB avx512,zmm,64,vmovdqu64
.section .note.GNU-stack,"",@progbits
