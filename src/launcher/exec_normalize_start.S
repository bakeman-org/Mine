/* SPDX-License-Identifier: MIT */
.text
.globl _start
.type _start,@function
_start:
 xor %ebp,%ebp
 mov (%rsp),%rdi
 lea 8(%rsp),%rsi
 lea 16(%rsp,%rdi,8),%rdx
 andq $-16,%rsp
 call exec_normalize_start
 mov %eax,%edi
 mov $231,%eax
 syscall
 ud2
.size _start,.-_start
.section .note.GNU-stack,"",@progbits
