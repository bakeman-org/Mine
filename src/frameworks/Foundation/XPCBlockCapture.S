/* SPDX-License-Identifier: MIT -- own x86_64 scalar block-entry capture, matching Mine invocation frame. */
.text
.p2align 4
.private_extern _mineXPCBlockCapture
_mineXPCBlockCapture:
    .cfi_startproc
    pushq %rbp
    .cfi_def_cfa_offset 16
    .cfi_offset %rbp,-16
    movq %rsp,%rbp
    .cfi_def_cfa_register %rbp
    subq $192,%rsp
    movq %rdi,0(%rsp)
    movq %rsi,8(%rsp)
    movq %rdx,16(%rsp)
    movq %rcx,24(%rsp)
    movq %r8,32(%rsp)
    movq %r9,40(%rsp)
    movdqu %xmm0,48(%rsp)
    movdqu %xmm1,64(%rsp)
    movdqu %xmm2,80(%rsp)
    movdqu %xmm3,96(%rsp)
    movdqu %xmm4,112(%rsp)
    movdqu %xmm5,128(%rsp)
    movdqu %xmm6,144(%rsp)
    movdqu %xmm7,160(%rsp)
    leaq 16(%rbp),%rax
    movq %rax,176(%rsp)
    movq %rsp,%rsi
    callq _mineXPCHandleBlockFrame
    leave
    .cfi_def_cfa %rsp,8
    retq
    .cfi_endproc
.subsections_via_symbols
