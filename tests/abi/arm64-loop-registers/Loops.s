// SPDX-License-Identifier: MIT
.text
.p2align 2
.globl _loop_registers
_loop_registers:
    mov x2, #0
    mov x3, #1
1:
    add x2, x2, x1
    eor x1, x1, x2, ror #7
    add w3, w3, #17
    sub x0, x0, #1
    cbnz x0, 1b
    eor x0, x2, x1
    add x0, x0, x3
    ret

.p2align 2
.globl _loop_stack_flags
_loop_stack_flags:
    mov x2, #0
1:
    stp x1, x2, [sp, #-16]!
    add x1, x1, #13
    ldp x3, x4, [sp], #16
    eor x2, x3, x4
    subs x0, x0, #1
    b.ne 1b
    cset x0, eq
    add x0, x0, x2
    ret

.p2align 2
.globl _loop_memory
_loop_memory:
    mov x2, #0
1:
    ldr x0, [x0]
    ldr x3, [x0, #8]
    add x2, x2, x3
    str x2, [x0, #16]
    subs x1, x1, #1
    b.ne 1b
    mov x0, x2
    ret

.p2align 2
.globl _loop_test_bit
_loop_test_bit:
1:
    add x1, x1, x0
    lsl x0, x0, #1
    tbz x0, #63, 1b
    mov x0, x1
    ret

// Exercise resident read/write aliases, 32-bit zero extension, large logical
// immediates and NZCV consumers. The interpreter is the independent reference.
.p2align 2
.globl _loop_resident_ops
_loop_resident_ops:
    mov x2, #0x1234
    mov x3, x1
    mov x4, #0x1111
1:
    adds x1, x1, x2, lsl #3
    cset x4, cs
    cinc x3, x3, vs
    add x1, x1, x4
    sub x2, x2, x1, asr #5
    and x2, x2, #0xffff0000ffff0000
    orn x3, x3, x2, ror #11
    orr w3, w3, #0xffff0000
    eon w4, w4, w4, ror #7
    adds w1, w1, #4095, lsl #12
    cinc x3, x3, vs
    cinc x3, x3, mi
    eor x1, x1, #0x8000000080000000
    add x2, x2, x2
    ands x2, x2, #0xfffffffffffffffe
    cinc x3, x3, mi
    cinc x3, x3, eq
    subs x0, x0, #1
    b.ne 1b
    eor x0, x1, x2
    eor x0, x0, x3
    eor x0, x0, x4
    ret

// Conditional comparisons must preserve resident operands and publish either
// arithmetic NZCV or the encoded fallback flags before later flag consumers.
.p2align 2
.globl _loop_conditional_compare
_loop_conditional_compare:
    mov x2, #31
    mov x3, #0
1:
    cmp x1, x2
    ccmp x1, x2, #4, hs
    cinc x3, x3, eq
    ccmn w1, #31, #0, mi
    cinc x3, x3, vs
    ccmp xzr, x1, #2, le
    cinc x3, x3, cc
    ccmn w1, wzr, #8, ne
    cinc x3, x3, mi
    add x1, x1, x3
    eor x2, x2, x1, ror #9
    subs x0, x0, #1
    b.ne 1b
    eor x0, x1, x2
    eor x0, x0, x3
    ret

// Alternate the arithmetic and immediate NZCV paths across native loop
// budget yields. The fall-through must expose the final arithmetic flags.
.p2align 2
.globl _loop_ccmp_branch
_loop_ccmp_branch:
1:
    sub x0, x0, #1
    tst x0, #1
    ccmp x0, #0, #0, eq
    b.ne 1b
    mrs x0, nzcv
    ret

// The synthetic flags take the branch, while the arithmetic case may take
// either path. Read NZCV after leaving the fused native block.
.p2align 2
.globl _test_ccmn_branch
_test_ccmn_branch:
    tst w0, w0
    ccmn w1, #31, #2, mi
    b.hi 1f
    mov x2, #0
    b 2f
1:
    mov x2, #1
2:
    mrs x0, nzcv
    orr x0, x0, x2
    ret

// D-form writes clear the high half. SRSRA must round each signed lane,
// add its previous value and wrap at the lane width.
.p2align 2
.globl _shift_lanes
_shift_lanes:
    movi v0.16b, #0xa0
    movi v1.16b, #0x81
    sli v0.8b, v1.8b, #3
    str q0, [x0]
    srsra v1.16b, v1.16b, #1
    str q1, [x0, #16]
    sli d0, d1, #1
    str q0, [x0, #32]
    ret
