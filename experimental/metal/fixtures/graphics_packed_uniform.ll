; SPDX-License-Identifier: MIT -- independently authored byte-addressed uniform and switch probe.
target datalayout = "e-p:64:64-p1:64:64-p2:64:64-i64:64-v16:16-v24:32-v32:32-v48:64-v96:128-v192:256-v256:256-v512:512-v1024:1024-n8:16:32"
target triple = "air64-apple-macosx15.0.0"

%Params = type <{ i8, [8 x i8], i16 }>
%Channels = type { float, float, float }

define <{ <4 x float>, float }> @packed_vertex(i32 %id, ptr addrspace(2) readonly %positions) {
  %index = zext i32 %id to i64
  %ptr = getelementptr inbounds <2 x float>, ptr addrspace(2) %positions, i64 %index
  %xy = load <2 x float>, ptr addrspace(2) %ptr, align 8
  %x = extractelement <2 x float> %xy, i32 0
  %y = extractelement <2 x float> %xy, i32 1
  %clip_x = insertelement <4 x float> <float 0.0, float 0.0, float 0.0, float 1.0>, float %x, i32 0
  %clip = insertelement <4 x float> %clip_x, float %y, i32 1
  %first = icmp eq i32 %id, 0
  %mode = select i1 %first, float 0.0, float 4.0
  %position = insertvalue <{ <4 x float>, float }> undef, <4 x float> %clip, 0
  %output = insertvalue <{ <4 x float>, float }> %position, float %mode, 1
  ret <{ <4 x float>, float }> %output
}

define internal fastcc %Channels @packed_channels(i32 %mode, ptr addrspace(2) readonly %params) {
entry:
  switch i32 %mode, label %done [
    i32 4, label %read
    i32 0, label %left
    i32 3, label %center
    i32 2, label %left
    i32 7, label %done
  ]
left:
  %first = load i8, ptr addrspace(2) %params, align 1
  %has_data = icmp eq i8 %first, 99
  %first_index = select i1 %has_data, i32 0, i32 3
  br label %read
read:
  %index = phi i32 [ 3, %entry ], [ %first_index, %left ]
  %addr = getelementptr inbounds %Params, ptr addrspace(2) %params, i32 0, i32 1, i32 %index
  %unaligned = load float, ptr addrspace(2) %addr, align 1
  br label %done
center:
  br label %done
done:
  %red = phi float [ 0.0, %entry ], [ 0.0, %entry ], [ %unaligned, %read ], [ 0.5, %center ]
  %tail = getelementptr inbounds %Params, ptr addrspace(2) %params, i32 0, i32 2
  %signed_flag = load i16, ptr addrspace(2) %tail, align 1
  %negative = icmp slt i16 %signed_flag, 0
  %green = select i1 %negative, float 0.5, float 0.0
  %part = insertvalue %Channels poison, float %red, 0
  %color = insertvalue %Channels %part, float %green, 1
  ret %Channels %color
}

declare i32 @air.convert.s.i32.f.f32(float)
; Constant address space and air.read still apply without LLVM readonly.
define <4 x float> @packed_fragment(float %mode, <2 x float> %point_coord, ptr addrspace(2) %params) {
  %mode_int = call i32 @air.convert.s.i32.f.f32(float %mode)
  %record = call fastcc %Channels @packed_channels(i32 %mode_int, ptr addrspace(2) %params)
  %red = extractvalue %Channels %record, 0
  %green = extractvalue %Channels %record, 1
  %point_x = extractelement <2 x float> %point_coord, i32 0
  %blue = fmul float %point_x, 0.5
  %color_r = insertelement <4 x float> <float 0.0, float 0.0, float 0.0, float 1.0>, float %red, i32 0
  %color_g = insertelement <4 x float> %color_r, float %green, i32 1
  %color = insertelement <4 x float> %color_g, float %blue, i32 2
  ret <4 x float> %color
}

!air.version = !{!0}
!air.vertex = !{!1}
!air.fragment = !{!2}
!0 = !{i32 2, i32 6, i32 0}
!1 = !{ptr @packed_vertex, !3, !4}
!2 = !{ptr @packed_fragment, !5, !6}
!3 = !{!7, !8}
!4 = !{!9, !10}
!5 = !{!11}
!6 = !{!12, !13, !14}
!7 = !{!"air.position", !"air.arg_type_name", !"float4"}
!8 = !{!"air.vertex_output", !"generated(packed_mode)", !"air.arg_type_name", !"float"}
!9 = !{i32 0, !"air.vertex_id", !"air.arg_type_name", !"uint"}
!10 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 8, !"air.arg_type_align_size", i32 8, !"air.arg_type_name", !"float2"}
!11 = !{!"air.render_target", i32 0, i32 0, !"air.arg_type_name", !"float4"}
!12 = !{i32 0, !"air.fragment_input", !"generated(packed_mode)", !"air.center", !"air.perspective", !"air.arg_type_name", !"float"}
!13 = !{i32 1, !"air.point_coord", !"air.arg_type_name", !"float2"}
!14 = !{i32 2, !"air.buffer", !"air.location_index", i32 2, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 11, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"Packed"}
