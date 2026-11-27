; SPDX-License-Identifier: MIT
target datalayout = "e-p:64:64-p1:64:64-p2:64:64-i64:64-n8:16:32:64"
target triple = "air64-apple-macosx15.0.0"

define void @group_shape(ptr addrspace(1) %output, <3 x i32> %gid, <3 x i32> %size, i32 %local_index) {
entry:
  %x = extractelement <3 x i32> %gid, i32 0
  %y = extractelement <3 x i32> %gid, i32 1
  %z = extractelement <3 x i32> %gid, i32 2
  %row = mul i32 %y, 12
  %plane = mul i32 %z, 96
  %offset = add i32 %row, %plane
  %pixel = add i32 %offset, %x
  %a = extractelement <3 x i32> %size, i32 0
  %b = extractelement <3 x i32> %size, i32 1
  %c = extractelement <3 x i32> %size, i32 2
  %height = shl i32 %b, 4
  %depth = shl i32 %c, 8
  %index = shl i32 %local_index, 12
  %xy = or i32 %a, %height
  %xyz = or i32 %xy, %depth
  %value = or i32 %index, %xyz
  %address = getelementptr i32, ptr addrspace(1) %output, i32 %pixel
  store i32 %value, ptr addrspace(1) %address
  ret void
}

!air.kernel = !{!0}
!0 = !{ptr @group_shape, !1, !2}
!1 = !{}
!2 = !{!3, !4, !5, !6}
!3 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.write", !"air.arg_type_name", !"uint", !"air.arg_name", !"output"}
!4 = !{i32 1, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint3"}
!5 = !{i32 2, !"air.threads_per_threadgroup", !"air.arg_type_name", !"uint3"}
!6 = !{i32 3, !"air.thread_index_in_threadgroup", !"air.arg_type_name", !"uint"}
