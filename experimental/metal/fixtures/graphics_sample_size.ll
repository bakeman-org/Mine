; SPDX-License-Identifier: MIT -- sampled coordinates and mip dimensions share a texture.
target datalayout = "e-p:64:64-p1:64:64-p2:64:64-i64:64-v16:16-v24:32-v32:32-v48:64-v96:128-v192:256-v256:256-v512:512-v1024:1024-n8:16:32"
target triple = "air64-apple-macosx15.0.0"

declare { <4 x float>, i8 } @air.sample_texture_2d.v4f32(ptr addrspace(1), ptr addrspace(2), <2 x float>, i1, <2 x i32>, i1, float, float, i32)
declare float @air.convert.f.f32.u.i32(i32)
declare i32 @air.get_width_texture_2d(ptr addrspace(1), i32)
declare i32 @air.get_height_texture_2d(ptr addrspace(1), i32)

define <{ <4 x float>, <2 x float> }> @size_vertex(<4 x float> %pos, <2 x float> %uv) {
  %position = insertvalue <{ <4 x float>, <2 x float> }> poison, <4 x float> %pos, 0
  %out = insertvalue <{ <4 x float>, <2 x float> }> %position, <2 x float> %uv, 1
  ret <{ <4 x float>, <2 x float> }> %out
}

define <4 x float> @size_fragment(<2 x float> %uv, ptr addrspace(1) %image, ptr addrspace(2) %sampler) {
  %result = call { <4 x float>, i8 } @air.sample_texture_2d.v4f32(ptr addrspace(1) %image, ptr addrspace(2) %sampler, <2 x float> %uv, i1 true, <2 x i32> zeroinitializer, i1 false, float 0.0, float 0.0, i32 0)
  %color = extractvalue { <4 x float>, i8 } %result, 0
  %x = extractelement <2 x float> %uv, i32 0
  %left = fcmp olt float %x, 0.5
  %level = select i1 %left, i32 2, i32 1
  %width = call i32 @air.get_width_texture_2d(ptr addrspace(1) %image, i32 %level)
  %height = call i32 @air.get_height_texture_2d(ptr addrspace(1) %image, i32 %level)
  %wf = call float @air.convert.f.f32.u.i32(i32 %width)
  %hf = call float @air.convert.f.f32.u.i32(i32 %height)
  %w = fmul float %wf, 0.0625
  %h = fmul float %hf, 0.0625
  %with_width = insertelement <4 x float> %color, float %w, i32 2
  %out = insertelement <4 x float> %with_width, float %h, i32 3
  ret <4 x float> %out
}

!air.version = !{!0}
!air.vertex = !{!1}
!air.fragment = !{!2}
!0 = !{i32 2, i32 6, i32 0}
!1 = !{ptr @size_vertex, !3, !4}
!2 = !{ptr @size_fragment, !5, !6}
!3 = !{!7, !8}
!4 = !{!9, !10}
!5 = !{!11}
!6 = !{!12, !13, !14}
!7 = !{!"air.position", !"air.arg_type_name", !"float4"}
!8 = !{!"air.vertex_output", !"generated(coord)", !"air.arg_type_name", !"float2"}
!9 = !{i32 0, !"air.vertex_input", !"air.location_index", i32 0, i32 1, !"air.arg_type_name", !"float4"}
!10 = !{i32 1, !"air.vertex_input", !"air.location_index", i32 1, i32 1, !"air.arg_type_name", !"float2"}
!11 = !{!"air.render_target", i32 0, i32 0, !"air.arg_type_name", !"float4"}
!12 = !{i32 0, !"air.fragment_input", !"generated(coord)", !"air.center", !"air.perspective", !"air.arg_type_name", !"float2"}
!13 = !{i32 1, !"air.texture", !"air.location_index", i32 0, i32 1, !"air.sample", !"air.arg_type_name", !"texture2d<float, sample>"}
!14 = !{i32 2, !"air.sampler", !"air.location_index", i32 0, i32 1, !"air.arg_type_name", !"sampler"}
