; SPDX-License-Identifier: MIT -- true half arithmetic/conversion from f32 buffers; no half SSBO claim.
target datalayout = "e-p:64:64-p1:64:64-i64:64-n8:16:32:64"
target triple = "air64-apple-macosx15.0.0"
define void @own_half(ptr addrspace(1) %left, ptr addrspace(1) %right, ptr addrspace(1) %out_add, ptr addrspace(1) %out_sub, ptr addrspace(1) %out_mul, ptr addrspace(1) %out_div, ptr addrspace(2) %limit, <3 x i32> %gid) {
entry:
  %x = extractelement <3 x i32> %gid, i32 0
  %n = load i32, ptr addrspace(2) %limit, align 4
  %inside = icmp ult i32 %x, %n
  br i1 %inside, label %work, label %exit
work:
  %pa = getelementptr float, ptr addrspace(1) %left, i32 %x
  %pb = getelementptr float, ptr addrspace(1) %right, i32 %x
  %a = load float, ptr addrspace(1) %pa, align 4
  %b = load float, ptr addrspace(1) %pb, align 4
  %ha = fptrunc float %a to half
  %hb = fptrunc float %b to half
  %sum = fadd half %ha, %hb
  %difference = fsub half %ha, %hb
  %product = fmul half %ha, %hb
  %quotient = fdiv half %ha, %hb
  %fa = fpext half %sum to float
  %fs = fpext half %difference to float
  %fm = fpext half %product to float
  %fd = fpext half %quotient to float
  %oa = getelementptr float, ptr addrspace(1) %out_add, i32 %x
  %os = getelementptr float, ptr addrspace(1) %out_sub, i32 %x
  %om = getelementptr float, ptr addrspace(1) %out_mul, i32 %x
  %od = getelementptr float, ptr addrspace(1) %out_div, i32 %x
  store float %fa, ptr addrspace(1) %oa, align 4
  store float %fs, ptr addrspace(1) %os, align 4
  store float %fm, ptr addrspace(1) %om, align 4
  store float %fd, ptr addrspace(1) %od, align 4
  br label %exit
exit:
  ret void
}
!air.kernel = !{!0}
!0 = !{ptr @own_half, !1, !2}
!1 = !{}
!2 = !{!3, !4, !5, !6, !7, !8, !9, !10}
!3 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.arg_name", !"left"}
!4 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read", !"air.arg_name", !"right"}
!5 = !{i32 2, !"air.buffer", !"air.location_index", i32 2, i32 1, !"air.write", !"air.arg_name", !"out_add"}
!6 = !{i32 3, !"air.buffer", !"air.location_index", i32 3, i32 1, !"air.write", !"air.arg_name", !"out_sub"}
!7 = !{i32 4, !"air.buffer", !"air.location_index", i32 4, i32 1, !"air.write", !"air.arg_name", !"out_mul"}
!8 = !{i32 5, !"air.buffer", !"air.location_index", i32 5, i32 1, !"air.write", !"air.arg_name", !"out_div"}
!9 = !{i32 6, !"air.buffer", !"air.location_index", i32 6, i32 1, !"air.read", !"air.arg_name", !"limit"}
!10 = !{i32 7, !"air.thread_position_in_grid", !"air.arg_name", !"gid", !"air.arg_type_name", !"uint3"}
