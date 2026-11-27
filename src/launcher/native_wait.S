/* SPDX-License-Identifier: MIT -- owned RX temporary-mask ppoll postlude. */
.text
.globl mine_wait_begin,mine_wait_saved_flags,mine_wait_after_clear,mine_wait_context_end,mine_wait_code_end,mine_wait_end
.globl mine_wait_current,mine_wait_epoch,mine_wait_continuation
mine_wait_begin:
    syscall
    mov mine_wait_current(%rip),%rcx
    mov (%rcx),%rcx
    mov %r11,24(%rcx)
mine_wait_saved_flags:
    cmp $-4,%rax
    jne 1f
    mov mine_wait_epoch(%rip),%r11
    mov (%r11),%r11
    cmp %r11,16(%rcx)
    jne 1f
    /* No application callback ran. Linux updates ppoll's raw remaining time. */
    mov 24(%rcx),%r11
    push %r11
    popfq
    mov 80(%rcx),%rax
    jmp mine_wait_begin
1:
    mov 40(%rcx),%r11
    mov mine_wait_current(%rip),%r10
    mov %r11,(%r10)
mine_wait_after_clear:
    movl $0,48(%rcx)
    mov 56(%rcx),%rdi
    mov 64(%rcx),%rsi
    mov 72(%rcx),%r10
    mov 24(%rcx),%r11
    push %r11
    popfq
    mov mine_wait_continuation(%rip),%rcx
mine_wait_context_end:
    jmp *%rcx
mine_wait_code_end:
    .balign 8
mine_wait_current:
    .quad 0
mine_wait_epoch:
    .quad 0
mine_wait_continuation:
    .quad 0
mine_wait_end:
.section .note.GNU-stack,"",@progbits
