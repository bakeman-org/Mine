; SPDX-License-Identifier: MIT -- own constant-buffer / conservative FP fixture.
target datalayout = "e-p:64:64-p1:64:64-p2:64:64-i64:64-n8:16:32:64"
target triple = "air64-apple-macosx15.0.0"
define void @own_constant_fp(ptr addrspace(1) %input, ptr addrspace(2) readonly %parameters, ptr addrspace(2) readonly %limit, ptr addrspace(1) %output, <2 x i32> %gid) {
entry:
  %x = extractelement <2 x i32> %gid, i32 0
  %n = load i32, ptr addrspace(2) %limit, align 4
  %inside = icmp ult i32 %x, %n
  br i1 %inside, label %work, label %exit
work:
  %ip = getelementptr float, ptr addrspace(1) %input, i32 %x
  %value = load float, ptr addrspace(1) %ip, align 4
  %scale = load float, ptr addrspace(2) %parameters, align 4
  %offsetp = getelementptr float, ptr addrspace(2) %parameters, i32 1
  %offset = load float, ptr addrspace(2) %offsetp, align 4
  %product = fmul fast float %value, %scale
  %answer = fadd fast float %product, %offset
  %op = getelementptr float, ptr addrspace(1) %output, i32 %x
  store float %answer, ptr addrspace(1) %op, align 4
  br label %exit
exit:
  ret void
}
!air.kernel = !{!0}
!0 = !{ptr @own_constant_fp, !1, !2}
!1 = !{}
!2 = !{!3, !4, !5, !6, !7}
!3 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.arg_type_name", !"float", !"air.arg_name", !"input"}
!4 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read", !"air.arg_type_name", !"float", !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_name", !"parameters"}
!5 = !{i32 2, !"air.buffer", !"air.location_index", i32 2, i32 1, !"air.read", !"air.arg_type_name", !"uint", !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_name", !"limit"}
!6 = !{i32 3, !"air.buffer", !"air.location_index", i32 3, i32 1, !"air.write", !"air.arg_type_name", !"float", !"air.arg_name", !"output"}
!7 = !{i32 4, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint2", !"air.arg_name", !"gid"}
