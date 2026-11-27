; SPDX-License-Identifier: MIT -- independently authored AIR/LLVM compute fixture.
target datalayout = "e-p:64:64-p1:64:64-i64:64-n8:16:32:64"
target triple = "air64-apple-macosx15.0.0"

define void @own_compute(ptr addrspace(1) %in_u, ptr addrspace(1) %out_u, ptr addrspace(1) %in_f, ptr addrspace(1) %out_f, ptr addrspace(1) %limit, <3 x i32> %gid) {
entry:
  %x = extractelement <3 x i32> %gid, i32 0
  %n = load i32, ptr addrspace(1) %limit, align 4
  %inside = icmp ult i32 %x, %n
  br i1 %inside, label %work, label %exit
work:
  %ip = getelementptr i32, ptr addrspace(1) %in_u, i32 %x
  %a = load i32, ptr addrspace(1) %ip, align 4
  %parity = and i32 %a, 1
  %even = icmp eq i32 %parity, 0
  br i1 %even, label %yes, label %no
yes:
  %plus = add i32 %a, 13
  br label %merge
no:
  %times = mul i32 %a, 7
  br label %merge
merge:
  %choice = phi i32 [ %plus, %yes ], [ %times, %no ]
  %answer = add i32 %choice, %x
  %op = getelementptr i32, ptr addrspace(1) %out_u, i32 %x
  store i32 %answer, ptr addrspace(1) %op, align 4
  %fp = getelementptr float, ptr addrspace(1) %in_f, i32 %x
  %f = load float, ptr addrspace(1) %fp, align 4
  %half = fmul float %f, 5.000000e-01
  %xf = uitofp i32 %x to float
  %fanswer = fadd float %half, %xf
  %fop = getelementptr float, ptr addrspace(1) %out_f, i32 %x
  store float %fanswer, ptr addrspace(1) %fop, align 4
  br label %exit
exit:
  ret void
}

!air.kernel = !{!0}
!air.version = !{!8}
!0 = !{ptr @own_compute, !1, !2}
!1 = !{}
!2 = !{!3, !4, !5, !6, !7, !9}
!3 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.arg_name", !"in_u"}
!4 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.write", !"air.arg_name", !"out_u"}
!5 = !{i32 2, !"air.buffer", !"air.location_index", i32 2, i32 1, !"air.read", !"air.arg_name", !"in_f"}
!6 = !{i32 3, !"air.buffer", !"air.location_index", i32 3, i32 1, !"air.write", !"air.arg_name", !"out_f"}
!7 = !{i32 4, !"air.buffer", !"air.location_index", i32 4, i32 1, !"air.read", !"air.arg_name", !"limit"}
!8 = !{i32 2, i32 6, i32 0}
!9 = !{i32 5, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint3", !"air.arg_name", !"gid"}
