; SPDX-License-Identifier: MIT -- independently authored image compute algorithm.
target datalayout = "e-p:64:64-p1:64:64-i64:64-n8:16:32:64"
target triple = "air64-apple-macosx15.0.0"
declare <4 x float> @air.read_texture_2d.v4f32(ptr addrspace(1), <2 x i32>, i32, i32)
declare void @air.write_texture_2d.v4f32(ptr addrspace(1), <2 x i32>, <4 x float>, i32, i32)
define void @own_storage_transform(ptr addrspace(1) %source, ptr addrspace(1) %destination, ptr addrspace(1) %extent, ptr addrspace(1) %bias, <2 x i32> %gid) {
entry:
  %x = extractelement <2 x i32> %gid, i32 0
  %y = extractelement <2 x i32> %gid, i32 1
  %width = load i32, ptr addrspace(1) %extent, align 4
  %hp = getelementptr i32, ptr addrspace(1) %extent, i32 1
  %height = load i32, ptr addrspace(1) %hp, align 4
  %inside_x = icmp ult i32 %x, %width
  %inside_y = icmp ult i32 %y, %height
  %inside = and i1 %inside_x, %inside_y
  br i1 %inside, label %work, label %exit
work:
  %color = call <4 x float> @air.read_texture_2d.v4f32(ptr addrspace(1) %source, <2 x i32> %gid, i32 0, i32 1)
  %scaled = fmul <4 x float> %color, <float 5.000000e-01, float 1.250000e+00, float -2.000000e+00, float 1.000000e+00>
  %shifted = fadd <4 x float> %scaled, <float 2.000000e+00, float -3.000000e+00, float 5.000000e-01, float 2.500000e-01>
  %b = load float, ptr addrspace(1) %bias, align 4
  %bv0 = insertelement <4 x float> zeroinitializer, float %b, i32 0
  %bv1 = insertelement <4 x float> %bv0, float %b, i32 1
  %bv2 = insertelement <4 x float> %bv1, float %b, i32 2
  %bv3 = insertelement <4 x float> %bv2, float %b, i32 3
  %result = fadd <4 x float> %shifted, %bv3
  call void @air.write_texture_2d.v4f32(ptr addrspace(1) %destination, <2 x i32> %gid, <4 x float> %result, i32 0, i32 2)
  br label %exit
exit:
  ret void
}
!air.kernel = !{!0}
!0 = !{ptr @own_storage_transform, !1, !2}
!1 = !{}
!2 = !{!3, !4, !5, !6, !7}
!3 = !{i32 0, !"air.texture", !"air.location_index", i32 0, i32 1, !"air.read", !"air.arg_type_name", !"texture2d<float, read>", !"air.arg_name", !"source"}
!4 = !{i32 1, !"air.texture", !"air.location_index", i32 1, i32 1, !"air.write", !"air.arg_type_name", !"texture2d<float, write>", !"air.arg_name", !"destination"}
!5 = !{i32 2, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.arg_type_name", !"uint", !"air.arg_name", !"extent"}
!6 = !{i32 3, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read", !"air.arg_type_name", !"float", !"air.arg_name", !"bias"}
!7 = !{i32 4, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint2", !"air.arg_name", !"gid"}
