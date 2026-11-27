/* SPDX-License-Identifier: MIT -- Mine-owned Linux syscall boundary.
 * Kernel entry has the original C caller's stack and an adjacent restart PC.
 * Existing arena signal projection therefore retains its original-frame rules.
 */
.text
.globl mine_native_bridge_syscall
.hidden mine_native_bridge_syscall
.type mine_native_bridge_syscall,@function
mine_native_bridge_syscall:
 .cfi_startproc
 endbr64
 # Inclusive dispatch and ptrace use the native instruction directly.
 xor %r11d,%r11d
 cmpb $0,mine_native_bridge_gate_required(%rip)
 je .Lbridge_args
 push %rdi
 .cfi_adjust_cfa_offset 8
 .cfi_offset %rdi,-16
 push %rsi
 .cfi_adjust_cfa_offset 8
 .cfi_offset %rsi,-24
 push %rdx
 .cfi_adjust_cfa_offset 8
 .cfi_offset %rdx,-32
 push %rcx
 .cfi_adjust_cfa_offset 8
 .cfi_offset %rcx,-40
 push %r8
 .cfi_adjust_cfa_offset 8
 .cfi_offset %r8,-48
 push %r9
 .cfi_adjust_cfa_offset 8
 .cfi_offset %r9,-56
 sub $8,%rsp
 .cfi_adjust_cfa_offset 8
 call mine_native_bridge_syscall_gate
 mov %rax,%r11
 add $8,%rsp
 .cfi_adjust_cfa_offset -8
 pop %r9
 .cfi_adjust_cfa_offset -8
 .cfi_restore %r9
 pop %r8
 .cfi_adjust_cfa_offset -8
 .cfi_restore %r8
 pop %rcx
 .cfi_adjust_cfa_offset -8
 .cfi_restore %rcx
 pop %rdx
 .cfi_adjust_cfa_offset -8
 .cfi_restore %rdx
 pop %rsi
 .cfi_adjust_cfa_offset -8
 .cfi_restore %rsi
 pop %rdi
 .cfi_adjust_cfa_offset -8
 .cfi_restore %rdi
.Lbridge_args:
 mov %rdi,%rax
 mov %rsi,%rdi
 mov %rdx,%rsi
 mov %rcx,%rdx
 mov %r8,%r10
 mov %r9,%r8
 mov 8(%rsp),%r9
 test %r11,%r11
 jz .Lbridge_raw
 notrack jmp *%r11
.Lbridge_raw:
 syscall
.globl mine_native_bridge_syscall_continuation
.hidden mine_native_bridge_syscall_continuation
mine_native_bridge_syscall_continuation:
 cmp $-4095,%rax
 jae .Lbridge_error
 ret
.Lbridge_error:
 push %rax
 .cfi_adjust_cfa_offset 8
 call __errno_location@PLT
 pop %rdx
 .cfi_adjust_cfa_offset -8
 neg %edx
 mov %edx,(%rax)
 mov $-1,%rax
 ret
 .cfi_endproc
.size mine_native_bridge_syscall,.-mine_native_bridge_syscall
.section .note.GNU-stack,"",@progbits
