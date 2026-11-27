; SPDX-License-Identifier: MIT -- independent dynamic reduction/PHI and scalar-vector-select fixture.
target datalayout = "e-p:64:64-p1:64:64-i64:64-n8:16:32:64"
target triple = "air64-apple-macosx15.0.0"
declare float @air.convert.f.f32.s.i32(i32)
declare <4 x float> @air.fast_fmax.v4f32(<4 x float>, <4 x float>)
define void @own_loop(ptr addrspace(1) %counts, ptr addrspace(1) %output, ptr addrspace(2) %limit, <3 x i32> %gid) {
entry:
  %x = extractelement <3 x i32> %gid, i32 0
  %n = load i32, ptr addrspace(2) %limit, align 4
  %inside = icmp ult i32 %x, %n
  br i1 %inside, label %work, label %exit
work:
  %p = getelementptr i32, ptr addrspace(1) %counts, i32 %x
  %count = load i32, ptr addrspace(1) %p, align 4
  %positive = icmp sgt i32 %count, 0
  br i1 %positive, label %start, label %result
start:
  br label %loop
loop:
  %i = phi i32 [ 0, %start ], [ %next, %loop ]
  %acc = phi float [ 0.000000e+00, %start ], [ %sum, %loop ]
  %f = call float @air.convert.f.f32.s.i32(i32 %i)
  %sum = fadd float %acc, %f
  %next = add i32 %i, 1
  %more = icmp slt i32 %next, %count
  br i1 %more, label %loop, label %result
result:
  %reduction = phi float [ 0.000000e+00, %work ], [ %sum, %loop ]
  %v0 = insertelement <4 x float> undef, float %reduction, i32 0
  %v = shufflevector <4 x float> %v0, <4 x float> undef, <4 x i32> zeroinitializer
  %neg = fneg <4 x float> %v
  %maximum = call <4 x float> @air.fast_fmax.v4f32(<4 x float> %neg, <4 x float> %v)
  %chosen = select i1 %positive, <4 x float> %maximum, <4 x float> zeroinitializer
  %answer = extractelement <4 x float> %chosen, i32 0
  %op = getelementptr float, ptr addrspace(1) %output, i32 %x
  store float %answer, ptr addrspace(1) %op, align 4
  br label %exit
exit:
  ret void
}
!air.kernel = !{!0}
!0 = !{ptr @own_loop, !1, !2}
!1 = !{}
!2 = !{!3, !4, !5, !6}
!3 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.arg_name", !"counts"}
!4 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.write", !"air.arg_name", !"output"}
!5 = !{i32 2, !"air.buffer", !"air.location_index", i32 2, i32 1, !"air.read", !"air.arg_name", !"limit"}
!6 = !{i32 3, !"air.thread_position_in_grid", !"air.arg_name", !"gid", !"air.arg_type_name", !"uint3"}
