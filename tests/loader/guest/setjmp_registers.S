/* SPDX-License-Identifier: MIT -- callee-saved context/stack regression. */
.text
.globl _test_jump_registers
.p2align 4,0x90
_test_jump_registers:
    pushq %rbp
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $168,%rsp
    movq $0x11111111,%rbx
    movq $0x22222222,%rbp
    movq $0x33333333,%r12
    movq $0x44444444,%r13
    movq $0x55555555,%r14
    movq $0x66666666,%r15
    movq %rsp,%rdi
    callq __setjmp
    testl %eax,%eax
    jnz Ltestrestored
    movq $-1,%rbx
    movq $-1,%rbp
    movq $-1,%r12
    movq $-1,%r13
    movq $-1,%r14
    movq $-1,%r15
    movq %rsp,%rdi
    movl $7,%esi
    callq __longjmp
Ltestrestored:
    cmpl $7,%eax
    jne Ltestbad
    cmpq $0x11111111,%rbx
    jne Ltestbad
    cmpq $0x22222222,%rbp
    jne Ltestbad
    cmpq $0x33333333,%r12
    jne Ltestbad
    cmpq $0x44444444,%r13
    jne Ltestbad
    cmpq $0x55555555,%r14
    jne Ltestbad
    cmpq $0x66666666,%r15
    jne Ltestbad
    cmpq 16(%rsp),%rsp
    jne Ltestbad
    xorl %eax,%eax
    jmp Ltestdone
Ltestbad:
    movl $1,%eax
Ltestdone:
    addq $168,%rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    popq %rbp
    retq
