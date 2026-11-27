/* SPDX-License-Identifier: MIT */
.text
.globl mine_jump_unixthread
.hidden mine_jump_unixthread
.type mine_jump_unixthread,@function
mine_jump_unixthread:
    movq %rdi, -8(%rsi)
    movq %rsi, %rsp
    xorl %eax, %eax
    xorl %ebx, %ebx
    xorl %ecx, %ecx
    xorl %edx, %edx
    xorl %edi, %edi
    xorl %esi, %esi
    xorl %ebp, %ebp
    xorl %r8d, %r8d
    xorl %r9d, %r9d
    xorl %r10d, %r10d
    xorl %r11d, %r11d
    xorl %r12d, %r12d
    xorl %r13d, %r13d
    xorl %r14d, %r14d
    xorl %r15d, %r15d
    cld
    jmp *-8(%rsp)
.size mine_jump_unixthread,.-mine_jump_unixthread
.section .note.GNU-stack,"",@progbits
