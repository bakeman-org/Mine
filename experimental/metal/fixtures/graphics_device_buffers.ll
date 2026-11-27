; SPDX-License-Identifier: MIT -- independently authored AIR device buffer probe.
target datalayout = "e-p:64:64-p1:64:64-p2:64:64-i64:64-v16:16-v24:32-v32:32-v48:64-v96:128-v192:256-v256:256-v512:512-v1024:1024-n8:16:32"
target triple = "air64-apple-macosx15.0.0"

%Word = type { i32 }
%Packed = type <{ i8, <2 x half> }>

define void @seed_device_buffer(ptr addrspace(1) %output, i32 %index) {
  %address = getelementptr inbounds i32, ptr addrspace(1) %output, i32 %index
  %scaled = mul i32 %index, 16
  %value = add i32 %scaled, 32
  store i32 %value, ptr addrspace(1) %address, align 4
  ret void
}

define <{ <4 x float>, float }> @device_buffer_vertex(i32 %vertex, ptr addrspace(1) readonly %data) {
  %top_left = icmp eq i32 %vertex, 1
  %top_right = icmp eq i32 %vertex, 2
  %is_top = or i1 %top_left, %top_right
  %x = select i1 %top_right, float 0.5, float -0.75
  %y = select i1 %is_top, float 0.75, float -0.75
  %x_position = insertelement <4 x float> <float 0.0, float 0.0, float 0.0, float 1.0>, float %x, i32 0
  %position = insertelement <4 x float> %x_position, float %y, i32 1
  %index = select i1 %top_left, i32 0, i32 2
  %address = getelementptr inbounds %Word, ptr addrspace(1) %data, i32 %index, i32 0
  %value = load i32, ptr addrspace(1) %address, align 4
  %normalized = call float @air.convert.f.f32.u.i32(i32 %value)
  %red = fmul float %normalized, 0.0078125
  %part = insertvalue <{ <4 x float>, float }> undef, <4 x float> %position, 0
  %out = insertvalue <{ <4 x float>, float }> %part, float %red, 1
  ret <{ <4 x float>, float }> %out
}

declare float @air.convert.f.f32.u.i32(i32)

define <4 x float> @device_buffer_fragment(float %red, ptr addrspace(1) readonly %data) {
  %flag = load i8, ptr addrspace(1) %data, align 1
  %valid = icmp eq i8 %flag, -86
  %alpha = select i1 %valid, float 1.0, float 0.0
  %packed = getelementptr inbounds %Packed, ptr addrspace(1) %data, i32 0, i32 1
  %color16 = load <2 x half>, ptr addrspace(1) %packed, align 1
  %color = fpext <2 x half> %color16 to <2 x float>
  %green = extractelement <2 x float> %color, i32 0
  %blue = extractelement <2 x float> %color, i32 1
  %out_r = insertelement <4 x float> zeroinitializer, float %red, i32 0
  %out_g = insertelement <4 x float> %out_r, float %green, i32 1
  %out_b = insertelement <4 x float> %out_g, float %blue, i32 2
  %out = insertelement <4 x float> %out_b, float %alpha, i32 3
  ret <4 x float> %out
}

!air.version = !{!0}
!air.compile_options = !{!1}
!air.vertex = !{!2}
!air.fragment = !{!3}
!air.kernel = !{!4}
!0 = !{i32 2, i32 6, i32 0}
!1 = !{!"air.compile.denorms_disable"}
!2 = !{ptr @device_buffer_vertex, !5, !6}
!3 = !{ptr @device_buffer_fragment, !7, !8}
!4 = !{ptr @seed_device_buffer, !9, !10}
!5 = !{!11, !12}
!6 = !{!13, !14}
!7 = !{!15}
!8 = !{!16, !17}
!9 = !{}
!10 = !{!18, !19}
!11 = !{!"air.position", !"air.arg_type_name", !"float4"}
!12 = !{!"air.vertex_output", !"generated(device_red)", !"air.arg_type_name", !"float"}
!13 = !{i32 0, !"air.vertex_id", !"air.arg_type_name", !"uint"}
!14 = !{i32 1, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"Word"}
!15 = !{!"air.render_target", i32 0, i32 0, !"air.arg_type_name", !"float4"}
!16 = !{i32 0, !"air.fragment_input", !"generated(device_red)", !"air.center", !"air.perspective", !"air.arg_type_name", !"float"}
!17 = !{i32 1, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 5, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"Packed"}
!18 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_name", !"uint"}
!19 = !{i32 1, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint", !"air.arg_name", !"index"}
