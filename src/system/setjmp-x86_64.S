/* SPDX-License-Identifier: MIT
 * Mine guest-only Darwin x86_64 non-local jump contexts. The opaque public
 * buffers are 148/152 bytes; offsets below match the published Darwin ABI.
 * Registers/FP control are captured before calling any mask helper. There is
 * no host jmp_buf, host longjmp or Apple TSD pointer-munging dependency.
 */
.text
.p2align 4,0x90
.globl _setjmp
.globl __setjmp
.globl _sigsetjmp
_setjmp:
.cfi_startproc
    movl $1,%esi
    jmp Lcapture
.cfi_endproc
__setjmp:
.cfi_startproc
    xorl %esi,%esi
    jmp Lcapture
.cfi_endproc
_sigsetjmp:
.cfi_startproc
    testl %esi,%esi
    setne %sil
    movzbl %sil,%esi
Lcapture:
    movq %r15,48(%rdi)
    movq %r14,40(%rdi)
    movq %r13,32(%rdi)
    movq %r12,24(%rdi)
    movq %rbp,8(%rdi)
    movq %rbx,0(%rdi)
    leaq 8(%rsp),%rax
    movq %rax,16(%rdi)
    movq (%rsp),%rax
    movq %rax,56(%rdi)
    fnstcw 76(%rdi)
    stmxcsr 72(%rdi)
    movl %esi,84(%rdi)
    /* Alternate-stack delivery is not implemented by Mine's signal bridge. */
    movl $0,88(%rdi)
    testl %esi,%esi
    jz Lcaptured
    pushq %rdi
.cfi_adjust_cfa_offset 8
    callq _mine_jump_save_mask
    popq %rdi
.cfi_adjust_cfa_offset -8
Lcaptured:
    xorl %eax,%eax
    retq
.cfi_endproc

.p2align 4,0x90
.globl _longjmp
.globl __longjmp
.globl _siglongjmp
_longjmp:
.cfi_startproc
    movl $1,%edx
    jmp Lresume
.cfi_endproc
__longjmp:
.cfi_startproc
    xorl %edx,%edx
    jmp Lresume
.cfi_endproc
_siglongjmp:
.cfi_startproc
    movl 84(%rdi),%edx
Lresume:
    cld
    testl %edx,%edx
    jz Lrestore
    pushq %rdi
.cfi_adjust_cfa_offset 8
    pushq %rsi
.cfi_adjust_cfa_offset 8
    subq $8,%rsp
.cfi_adjust_cfa_offset 8
    callq _mine_jump_restore_mask
    addq $8,%rsp
.cfi_adjust_cfa_offset -8
    popq %rsi
.cfi_adjust_cfa_offset -8
    popq %rdi
.cfi_adjust_cfa_offset -8
Lrestore:
    movl %esi,%eax
    testl %eax,%eax
    jnz Lnonzero
    movl $1,%eax
Lnonzero:
    /* Restore control, clear outstanding x87 exceptions/register stack, and
     * restore the saved SSE status/control exactly as the Darwin contract. */
    fninit
    fldcw 76(%rdi)
    ldmxcsr 72(%rdi)
    movq 56(%rdi),%r11
    movq 16(%rdi),%r10
    movq 48(%rdi),%r15
    movq 40(%rdi),%r14
    movq 32(%rdi),%r13
    movq 24(%rdi),%r12
    movq 8(%rdi),%rbp
    movq 0(%rdi),%rbx
    movq %r10,%rsp
    jmpq *%r11
.cfi_endproc
