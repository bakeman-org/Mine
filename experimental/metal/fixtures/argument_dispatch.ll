; SPDX-License-Identifier: MIT -- a constant, a buffer and a texture in one indirect record.
target datalayout = "e-p:64:64-p1:64:64-p2:64:64-i64:64-n8:16:32:64"
target triple = "air64-apple-macosx15.0.0"

declare <4 x float> @air.read_texture_2d.v4f32(ptr addrspace(1), <2 x i32>, i32, i32)
define void @argument_dispatch(ptr addrspace(1) %output, ptr addrspace(1) %direct_image, ptr addrspace(2) %record) {
  %source = load ptr addrspace(1), ptr addrspace(2) %record, align 8
  %image_slot = getelementptr i8, ptr addrspace(2) %record, i64 8
  %indirect_image = load ptr addrspace(1), ptr addrspace(2) %image_slot, align 8
  %constant_slot = getelementptr i8, ptr addrspace(2) %record, i64 20
  %bias = load float, ptr addrspace(2) %constant_slot, align 4
  %value = load float, ptr addrspace(1) %source, align 4
  %d = call <4 x float> @air.read_texture_2d.v4f32(ptr addrspace(1) %direct_image, <2 x i32> zeroinitializer, i32 0, i32 1)
  %r = call <4 x float> @air.read_texture_2d.v4f32(ptr addrspace(1) %indirect_image, <2 x i32> zeroinitializer, i32 0, i32 1)
  %red = extractelement <4 x float> %d, i32 0
  %green = extractelement <4 x float> %r, i32 1
  %twice = fmul float %green, 2.0
  %a = fadd float %value, %bias
  %b = fadd float %a, %red
  %sum = fadd float %b, %twice
  store float %sum, ptr addrspace(1) %output, align 4
  ret void
}
!air.kernel = !{!0}
!0 = !{ptr @argument_dispatch, !1, !2}
!1 = !{}
!2 = !{!3, !4, !5}
!3 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.arg_type_name", !"float", !"air.arg_name", !"output"}
!4 = !{i32 1, !"air.texture", !"air.location_index", i32 0, i32 1, !"air.read", !"air.arg_type_name", !"texture2d<float, read>", !"air.arg_name", !"direct_image"}
!5 = !{i32 2, !"air.indirect_buffer", !"air.location_index", i32 2, i32 1, !"air.read",
       !"air.arg_type_size", i32 24, !"air.arg_type_align_size", i32 8, !"air.struct_type_info", !6}
!6 = !{i32 0, i32 8, i32 0, !"float", !"source", !"air.indirect_argument", !7,
       i32 8, i32 8, i32 0, !"texture2d<float, read>", !"image", !"air.indirect_argument", !8,
       i32 16, i32 4, i32 0, !"float", !"unused", !"air.indirect_argument", !10,
       i32 20, i32 4, i32 0, !"float", !"bias", !"air.indirect_argument", !9}
!7 = !{i32 0, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read", !"air.arg_type_name", !"float", !"air.arg_type_size", i32 4}
!8 = !{i32 1, !"air.texture", !"air.location_index", i32 3, i32 1, !"air.read", !"air.arg_type_name", !"texture2d<float, read>"}
!9 = !{i32 3, !"air.indirect_constant", !"air.location_index", i32 5, i32 1}
!10 = !{i32 2, !"air.indirect_constant", !"air.location_index", i32 4, i32 1}
