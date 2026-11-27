/* SPDX-License-Identifier: MIT */
.text
.globl _legacy_start
_legacy_start:
    movq %rsp, %rdi
    xorq %rbp, %rbp
    andq $-16, %rsp
    callq _check_start
    movl %eax, %edi
    callq _exit
    ud2
