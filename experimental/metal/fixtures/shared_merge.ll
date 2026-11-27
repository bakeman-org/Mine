; SPDX-License-Identifier: MIT -- own nested/shared-merge SSA fixture.
; Branch/PHI algorithms and literals authored for this test, no external shader input.
target datalayout = "e-p:64:64-p1:64:64-p2:64:64-i64:64-n8:16:32:64"
target triple = "air64-apple-macosx15.0.0"
define void @own_tree3(ptr addrspace(1) %input, ptr addrspace(2) readonly %limit, ptr addrspace(1) %outInt, ptr addrspace(1) %outFloat, <2 x i32> %gid) {
entry:
  %x = extractelement <2 x i32> %gid, i32 0
  %n = load i32, ptr addrspace(2) %limit, align 4
  %inBounds = icmp ult i32 %x, %n
  br i1 %inBounds, label %work, label %exit
work:
  %p = getelementptr float, ptr addrspace(1) %input, i32 %x
  %v = load float, ptr addrspace(1) %p, align 4
  %mask0 = and i32 %x, 1
  %test0 = icmp ne i32 %mask0, 0
  br i1 %test0, label %inner, label %leaf0
inner:
  %mask1 = and i32 %x, 2
  %test1 = icmp ne i32 %mask1, 0
  br i1 %test1, label %leaf1, label %leaf2
leaf0:
  %i0 = add i32 %x, 101
  %f0 = fadd float %v, 2.0
  br label %join
leaf1:
  %i1 = add i32 %x, 202
  %f1 = fadd float %v, 4.0
  br label %join
leaf2:
  %i2 = add i32 %x, 303
  %f2 = fadd float %v, 6.0
  br label %join
join:
  %answerI = phi i32 [%i0, %leaf0], [%i1, %leaf1], [%i2, %leaf2]
  %answerF = phi float [%f0, %leaf0], [%f1, %leaf1], [%f2, %leaf2]
  %pi = getelementptr i32, ptr addrspace(1) %outInt, i32 %x
  store i32 %answerI, ptr addrspace(1) %pi, align 4
  %pf = getelementptr float, ptr addrspace(1) %outFloat, i32 %x
  store float %answerF, ptr addrspace(1) %pf, align 4
  br label %exit
exit:
  ret void
}
define void @own_ladder4(ptr addrspace(1) %input, ptr addrspace(2) readonly %limit, ptr addrspace(1) %outInt, ptr addrspace(1) %outFloat, <2 x i32> %gid) {
entry:
  %x = extractelement <2 x i32> %gid, i32 0
  %n = load i32, ptr addrspace(2) %limit, align 4
  %inBounds = icmp ult i32 %x, %n
  br i1 %inBounds, label %work, label %exit
work:
  %p = getelementptr float, ptr addrspace(1) %input, i32 %x
  %v = load float, ptr addrspace(1) %p, align 4
  %mask0 = and i32 %x, 1
  %test0 = icmp ne i32 %mask0, 0
  br i1 %test0, label %level1, label %leaf0
level1:
  %mask1 = and i32 %x, 2
  %test1 = icmp ne i32 %mask1, 0
  br i1 %test1, label %level2, label %leaf1
level2:
  %mask2 = and i32 %x, 4
  %test2 = icmp ne i32 %mask2, 0
  br i1 %test2, label %leaf2, label %leaf3
leaf0:
  %i0 = add i32 %x, 101
  %f0 = fadd float %v, 2.0
  br label %join
leaf1:
  %i1 = add i32 %x, 202
  %f1 = fadd float %v, 4.0
  br label %join
leaf2:
  %i2 = add i32 %x, 303
  %f2 = fadd float %v, 6.0
  br label %join
leaf3:
  %i3 = add i32 %x, 404
  %f3 = fadd float %v, 8.0
  br label %join
join:
  %answerI = phi i32 [%i0, %leaf0], [%i1, %leaf1], [%i2, %leaf2], [%i3, %leaf3]
  %answerF = phi float [%f0, %leaf0], [%f1, %leaf1], [%f2, %leaf2], [%f3, %leaf3]
  %pi = getelementptr i32, ptr addrspace(1) %outInt, i32 %x
  store i32 %answerI, ptr addrspace(1) %pi, align 4
  %pf = getelementptr float, ptr addrspace(1) %outFloat, i32 %x
  store float %answerF, ptr addrspace(1) %pf, align 4
  br label %exit
exit:
  ret void
}
define void @own_fork4(ptr addrspace(1) %input, ptr addrspace(2) readonly %limit, ptr addrspace(1) %outInt, ptr addrspace(1) %outFloat, <2 x i32> %gid) {
entry:
  %x = extractelement <2 x i32> %gid, i32 0
  %n = load i32, ptr addrspace(2) %limit, align 4
  %inBounds = icmp ult i32 %x, %n
  br i1 %inBounds, label %work, label %exit
work:
  %p = getelementptr float, ptr addrspace(1) %input, i32 %x
  %v = load float, ptr addrspace(1) %p, align 4
  %mask0 = and i32 %x, 1
  %test0 = icmp ne i32 %mask0, 0
  br i1 %test0, label %left, label %right
left:
  %mask1 = and i32 %x, 2
  %test1 = icmp ne i32 %mask1, 0
  br i1 %test1, label %leaf0, label %leaf1
right:
  %mask2 = and i32 %x, 4
  %test2 = icmp ne i32 %mask2, 0
  br i1 %test2, label %leaf2, label %leaf3
leaf0:
  %i0 = add i32 %x, 101
  %f0 = fadd float %v, 2.0
  br label %join
leaf1:
  %i1 = add i32 %x, 202
  %f1 = fadd float %v, 4.0
  br label %join
leaf2:
  %i2 = add i32 %x, 303
  %f2 = fadd float %v, 6.0
  br label %join
leaf3:
  %i3 = add i32 %x, 404
  %f3 = fadd float %v, 8.0
  br label %join
join:
  %answerI = phi i32 [%i0, %leaf0], [%i1, %leaf1], [%i2, %leaf2], [%i3, %leaf3]
  %answerF = phi float [%f0, %leaf0], [%f1, %leaf1], [%f2, %leaf2], [%f3, %leaf3]
  %pi = getelementptr i32, ptr addrspace(1) %outInt, i32 %x
  store i32 %answerI, ptr addrspace(1) %pi, align 4
  %pf = getelementptr float, ptr addrspace(1) %outFloat, i32 %x
  store float %answerF, ptr addrspace(1) %pf, align 4
  br label %exit
exit:
  ret void
}
define void @own_plain(ptr addrspace(1) %input, ptr addrspace(2) readonly %limit, ptr addrspace(1) %outInt, ptr addrspace(1) %outFloat, <2 x i32> %gid) {
entry:
  %x = extractelement <2 x i32> %gid, i32 0
  %n = load i32, ptr addrspace(2) %limit, align 4
  %inside = icmp ult i32 %x, %n
  br i1 %inside, label %work, label %exit
work:
  %p = getelementptr float, ptr addrspace(1) %input, i32 %x
  %v = load float, ptr addrspace(1) %p, align 4
  %pi = getelementptr i32, ptr addrspace(1) %outInt, i32 %x
  store i32 %x, ptr addrspace(1) %pi, align 4
  %pf = getelementptr float, ptr addrspace(1) %outFloat, i32 %x
  store float %v, ptr addrspace(1) %pf, align 4
  br label %exit
exit:
  ret void
}
!air.kernel = !{!0, !10, !20, !30}
!0 = !{ptr @own_tree3, !1, !2}
!10 = !{ptr @own_ladder4, !1, !2}
!20 = !{ptr @own_fork4, !1, !2}
!30 = !{ptr @own_plain, !1, !2}
!1 = !{}
!2 = !{!3, !4, !5, !6, !7}
!3 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.arg_type_name", !"float", !"air.arg_name", !"input"}
!4 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read", !"air.arg_type_name", !"uint", !"air.arg_name", !"limit"}
!5 = !{i32 2, !"air.buffer", !"air.location_index", i32 2, i32 1, !"air.write", !"air.arg_type_name", !"uint", !"air.arg_name", !"outInt"}
!6 = !{i32 3, !"air.buffer", !"air.location_index", i32 3, i32 1, !"air.write", !"air.arg_type_name", !"float", !"air.arg_name", !"outFloat"}
!7 = !{i32 4, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint2", !"air.arg_name", !"gid"}
