/* SPDX-License-Identifier: MIT
 * An unknown method has no statically known prototype. Ask Cocoa for a
 * different receiver, or capture scalar/C-record arguments for NSInvocation. Fast
 * forwarding preserves all registers/stack, including aggregate and varargs
 * calls. For stret the hidden result pointer precedes self.
 */
.text
.macro FORWARD symbol, stret
.p2align 4
.private_extern \symbol
\symbol:
    .cfi_startproc
    pushq %rbp
    .cfi_def_cfa_offset 16
    .cfi_offset %rbp, -16
    movq %rsp, %rbp
    .cfi_def_cfa_register %rbp
    subq $240, %rsp
    movq %rdi, 0(%rsp)
    movq %rsi, 8(%rsp)
    movq %rdx, 16(%rsp)
    movq %rcx, 24(%rsp)
    movq %r8, 32(%rsp)
    movq %r9, 40(%rsp)
    movq %rax, 48(%rsp)
    movaps %xmm0, 64(%rsp)
    movaps %xmm1, 80(%rsp)
    movaps %xmm2, 96(%rsp)
    movaps %xmm3, 112(%rsp)
    movaps %xmm4, 128(%rsp)
    movaps %xmm5, 144(%rsp)
    movaps %xmm6, 160(%rsp)
    movaps %xmm7, 176(%rsp)
    .if \stret
        movq %rsi, %rdi
        movq %rdx, %rsi
    .endif
    movq %rsp, %rdx
    leaq 16(%rbp), %rcx
    movl $\stret, %r8d
    callq _mineCocoaDispatch
    testq %rax,%rax
    jz Lreturned\@
    .if \stret
        movq %rax, 8(%rsp)
    .else
        movq %rax, 0(%rsp)
    .endif
    movq 0(%rsp), %rdi
    movq 8(%rsp), %rsi
    movq 16(%rsp), %rdx
    movq 24(%rsp), %rcx
    movq 32(%rsp), %r8
    movq 40(%rsp), %r9
    movq 48(%rsp), %rax
    movaps 64(%rsp), %xmm0
    movaps 80(%rsp), %xmm1
    movaps 96(%rsp), %xmm2
    movaps 112(%rsp), %xmm3
    movaps 128(%rsp), %xmm4
    movaps 144(%rsp), %xmm5
    movaps 160(%rsp), %xmm6
    movaps 176(%rsp), %xmm7
    movq %rbp, %rsp
    popq %rbp
    .if \stret
        jmp _objc_msgSend_stret
    .else
        jmp _objc_msgSend
    .endif
Lreturned\@:
    movq 192(%rsp),%rax
    movq 200(%rsp),%rdx
    movaps 208(%rsp),%xmm0
    movaps 224(%rsp),%xmm1
    movq %rbp,%rsp
    popq %rbp
    .cfi_def_cfa %rsp,8
    retq
    .cfi_endproc
.endmacro
FORWARD _mineCocoaForward, 0
FORWARD _mineCocoaForwardStret, 1
.subsections_via_symbols
