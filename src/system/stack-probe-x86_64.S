/* SPDX-License-Identifier: MIT -- x86_64 Darwin compiler stack probe ABI.
 * The requested byte count is in RAX. The caller adjusts RSP after return.
 * Read each intervening 4 KiB page so the kernel's actual guard takes effect.
 */
.text
.p2align 4
.globl ____chkstk_darwin
____chkstk_darwin:
.cfi_startproc
    pushq %r11
.cfi_adjust_cfa_offset 8
.cfi_offset %r11, -16
    pushq %rax
.cfi_adjust_cfa_offset 8
.cfi_offset %rax, -24
    leaq 24(%rsp),%r11
Lcheck_page:
    cmpq $4096,%rax
    jb Lcheck_last
    subq $4096,%r11
    testb $0,(%r11)
    subq $4096,%rax
    jmp Lcheck_page
Lcheck_last:
    subq %rax,%r11
    testb $0,(%r11)
    popq %rax
.cfi_restore %rax
.cfi_adjust_cfa_offset -8
    popq %r11
.cfi_restore %r11
.cfi_adjust_cfa_offset -8
    retq
.cfi_endproc
