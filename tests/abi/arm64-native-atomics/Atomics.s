// SPDX-License-Identifier: MIT
// Real LSE encodings, including every width/order and W register zero-extension.
.text
.arch armv8.1-a+lse
.macro atomic_probe name, instruction, left, right, result
.globl _\name
_\name:
    msr nzcv,x3
    \instruction \left,\right,[x0]
    mrs x5,nzcv
    str x5,[x4]
    mov x0,\result
    ret
.endm
atomic_probe cas_1_r,casb,w1,w2,x1
atomic_probe cas_1_a,casab,w1,w2,x1
atomic_probe cas_1_l,caslb,w1,w2,x1
atomic_probe cas_1_al,casalb,w1,w2,x1
atomic_probe cas_2_r,cash,w1,w2,x1
atomic_probe cas_2_a,casah,w1,w2,x1
atomic_probe cas_2_l,caslh,w1,w2,x1
atomic_probe cas_2_al,casalh,w1,w2,x1
atomic_probe cas_4_r,cas,w1,w2,x1
atomic_probe cas_4_a,casa,w1,w2,x1
atomic_probe cas_4_l,casl,w1,w2,x1
atomic_probe cas_4_al,casal,w1,w2,x1
atomic_probe cas_8_r,cas,x1,x2,x1
atomic_probe cas_8_a,casa,x1,x2,x1
atomic_probe cas_8_l,casl,x1,x2,x1
atomic_probe cas_8_al,casal,x1,x2,x1
atomic_probe swp_1_r,swpb,w1,w2,x2
atomic_probe swp_1_a,swpab,w1,w2,x2
atomic_probe swp_1_l,swplb,w1,w2,x2
atomic_probe swp_1_al,swpalb,w1,w2,x2
atomic_probe swp_2_r,swph,w1,w2,x2
atomic_probe swp_2_a,swpah,w1,w2,x2
atomic_probe swp_2_l,swplh,w1,w2,x2
atomic_probe swp_2_al,swpalh,w1,w2,x2
atomic_probe swp_4_r,swp,w1,w2,x2
atomic_probe swp_4_a,swpa,w1,w2,x2
atomic_probe swp_4_l,swpl,w1,w2,x2
atomic_probe swp_4_al,swpal,w1,w2,x2
atomic_probe swp_8_r,swp,x1,x2,x2
atomic_probe swp_8_a,swpa,x1,x2,x2
atomic_probe swp_8_l,swpl,x1,x2,x2
atomic_probe swp_8_al,swpal,x1,x2,x2

.globl _cas_base_alias
_cas_base_alias:
casal w0,w1,[x0]
ret
.globl _cas_value_alias
_cas_value_alias:
casal x1,x1,[x0]
mov x0,x1
ret
.globl _swp_base_target
_swp_base_target:
swpal x1,x0,[x0]
ret
.globl _swp_base_source
_swp_base_source:
swpal x0,x1,[x0]
mov x0,x1
ret
.globl _cas_zero_expected
_cas_zero_expected:
casal xzr,x1,[x0]
ret
.globl _cas_zero_replacement
_cas_zero_replacement:
casal x1,xzr,[x0]
mov x0,x1
ret
.globl _swp_zero_source
_swp_zero_source:
swpal xzr,x1,[x0]
mov x0,x1
ret
.globl _swp_zero_target
_swp_zero_target:
swpal x1,xzr,[x0]
ret
.globl _reservation
_reservation:
mov x6,x3
ldxr x3,[x0]
swpal x1,x4,[x0]
stxr w5,x2,[x0]
stp x3,x4,[x6]
mov w0,w5
ret
.globl _atomic_loop
_atomic_loop:
mov x2,x1
1:
swpal x2,x3,[x0]
casal x2,x3,[x0]
subs x1,x1,#1
b.ne 1b
mov x0,x3
ret
.globl _cas_sp
_cas_sp:
sub sp,sp,#16
str x0,[sp]
casal x1,x2,[sp]
ldr x4,[sp]
str x4,[x3]
add sp,sp,#16
mov x0,x1
ret
.globl _swp_sp
_swp_sp:
sub sp,sp,#16
str x0,[sp]
swpal x1,x2,[sp]
ldr x4,[sp]
str x4,[x3]
add sp,sp,#16
mov x0,x2
ret
