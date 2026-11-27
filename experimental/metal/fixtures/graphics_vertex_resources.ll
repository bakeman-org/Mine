; SPDX-License-Identifier: MIT -- independently authored stage-specific sampling probe.
target datalayout = "e-p:64:64-p1:64:64-p2:64:64-i64:64-v16:16-v24:32-v32:32-v48:64-v96:128-v192:256-v256:256-v512:512-v1024:1024-n8:16:32"
target triple = "air64-apple-macosx15.0.0"

declare { <4 x half>, i8 } @air.sample_texture_2d.v4f16(ptr addrspace(1), ptr addrspace(2), <2 x float>, i1, <2 x i32>, i1, float, float, i32)

define <{ <4 x float>, <4 x float> }> @vertex_resources(i32 %vertex, ptr addrspace(2) readonly %positions, ptr addrspace(2) readonly %coordinates, ptr addrspace(1) readonly %texture, ptr addrspace(2) readonly %sampler) {
  %index = zext i32 %vertex to i64
  %position_address = getelementptr inbounds <2 x float>, ptr addrspace(2) %positions, i64 %index
  %position = load <2 x float>, ptr addrspace(2) %position_address, align 8
  %x = extractelement <2 x float> %position, i32 0
  %y = extractelement <2 x float> %position, i32 1
  %x_position = insertelement <4 x float> <float 0.0, float 0.0, float 0.0, float 1.0>, float %x, i32 0
  %clip = insertelement <4 x float> %x_position, float %y, i32 1
  %coordinate_address = getelementptr inbounds <2 x float>, ptr addrspace(2) %coordinates, i64 %index
  %coordinate = load <2 x float>, ptr addrspace(2) %coordinate_address, align 8
  %sample = call { <4 x half>, i8 } @air.sample_texture_2d.v4f16(ptr addrspace(1) %texture, ptr addrspace(2) %sampler, <2 x float> %coordinate, i1 true, <2 x i32> zeroinitializer, i1 false, float 0.0, float 0.0, i32 0)
  %half = extractvalue { <4 x half>, i8 } %sample, 0
  %color = fpext <4 x half> %half to <4 x float>
  %out_position = insertvalue <{ <4 x float>, <4 x float> }> undef, <4 x float> %clip, 0
  %out = insertvalue <{ <4 x float>, <4 x float> }> %out_position, <4 x float> %color, 1
  ret <{ <4 x float>, <4 x float> }> %out
}

define <4 x float> @fragment_resources(<4 x float> %vertex_color, ptr addrspace(1) readonly %texture, ptr addrspace(2) readonly %sampler) {
  %sample = call { <4 x half>, i8 } @air.sample_texture_2d.v4f16(ptr addrspace(1) %texture, ptr addrspace(2) %sampler, <2 x float> <float 0.5, float 0.5>, i1 true, <2 x i32> zeroinitializer, i1 false, float 0.0, float 0.0, i32 0)
  %half = extractvalue { <4 x half>, i8 } %sample, 0
  %fragment_color = fpext <4 x half> %half to <4 x float>
  %vertex_weighted = fmul <4 x float> %vertex_color, <float 0.75, float 0.75, float 0.75, float 0.75>
  %fragment_weighted = fmul <4 x float> %fragment_color, <float 0.25, float 0.25, float 0.25, float 0.25>
  %out = fadd <4 x float> %vertex_weighted, %fragment_weighted
  ret <4 x float> %out
}

!air.compile_options = !{!18}
!air.version = !{!0}
!air.vertex = !{!1}
!air.fragment = !{!2}
!0 = !{i32 2, i32 6, i32 0}
!1 = !{ptr @vertex_resources, !3, !4}
!2 = !{ptr @fragment_resources, !5, !6}
!3 = !{!7, !8}
!4 = !{!9, !10, !11, !12, !13}
!5 = !{!14}
!6 = !{!15, !16, !17}
!7 = !{!"air.position", !"air.arg_type_name", !"float4"}
!8 = !{!"air.vertex_output", !"generated(probe_color)", !"air.arg_type_name", !"float4"}
!9 = !{i32 0, !"air.vertex_id", !"air.arg_type_name", !"uint"}
!10 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 8, !"air.arg_type_align_size", i32 8, !"air.arg_type_name", !"float2"}
!11 = !{i32 2, !"air.buffer", !"air.location_index", i32 2, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 8, !"air.arg_type_align_size", i32 8, !"air.arg_type_name", !"float2"}
!12 = !{i32 3, !"air.texture", !"air.location_index", i32 3, i32 1, !"air.sample", !"air.arg_type_name", !"texture2d<half, sample>"}
!13 = !{i32 4, !"air.sampler", !"air.location_index", i32 4, i32 1, !"air.arg_type_name", !"sampler"}
!14 = !{!"air.render_target", i32 0, i32 0, !"air.arg_type_name", !"float4"}
!15 = !{i32 0, !"air.fragment_input", !"generated(probe_color)", !"air.center", !"air.perspective", !"air.arg_type_name", !"float4"}
!16 = !{i32 1, !"air.texture", !"air.location_index", i32 3, i32 1, !"air.sample", !"air.arg_type_name", !"texture2d<half, sample>"}
!17 = !{i32 2, !"air.sampler", !"air.location_index", i32 4, i32 1, !"air.arg_type_name", !"sampler"}

!18 = !{!"air.compile.denorms_disable"}
